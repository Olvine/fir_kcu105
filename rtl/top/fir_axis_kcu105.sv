// DEP: KCU105 wrapper for Vivado. IBUFDS, configuration-initialized
// registers and MARK_DEBUG attributes for an ILA are vendor-specific.
`default_nettype none
module fir_axis_kcu105 (
    input  wire clk_125mhz_p, clk_125mhz_n,
    input  wire cpu_reset,  // Button: active high, asynchronous.
    output wire [2:0] led  // [0] heartbeat [1] enabled [2] saturated
);
    wire clk;
    IBUFDS clk_ibuf (
        .I(clk_125mhz_p), .IB(clk_125mhz_n), .O(clk));
    (* ASYNC_REG = "TRUE" *)
    logic [1:0] rst_sync = 2'b11;
    always_ff @(posedge clk) rst_sync <= {rst_sync[0], cpu_reset};
    wire aresetn = !rst_sync[1];

    // AXI4-Lite manager: write CTRL = 1 once, then poll STATUS.
    logic [5:0] awaddr, araddr;
    logic awvalid, wvalid, bready, arvalid, rready;
    wire awready, wready, bvalid, arready, rvalid;
    wire [1:0] bresp, rresp;
    wire [31:0] rdata;
    logic enabled, saturated;
    logic [23:0] poll;
    always_ff @(posedge clk) begin
        if (!aresetn) begin
            awvalid <= 1'b0; wvalid <= 1'b0; bready <= 1'b0;
            arvalid <= 1'b0; rready <= 1'b0; enabled <= 1'b0;
            saturated <= 1'b0; poll <= 24'd0;
            awaddr <= 6'h00; araddr <= 6'h04;
        end else begin
            if (!enabled && !awvalid && !bready) begin
                awvalid <= 1'b1; wvalid <= 1'b1; bready <= 1'b1;
            end
            if (awvalid && awready) awvalid <= 1'b0;
            if (wvalid && wready) wvalid <= 1'b0;
            if (bvalid && bready) begin
                bready <= 1'b0;
                enabled <= bresp == 2'b00;
            end
            poll <= poll + 24'd1;
            if (enabled && poll == 24'd0 && !arvalid && !rready) begin
                arvalid <= 1'b1; rready <= 1'b1;
            end
            if (arvalid && arready) arvalid <= 1'b0;
            if (rvalid && rready) begin
                rready <= 1'b0;
                saturated <= rdata[0];
            end
        end
    end

    // AXI4-Stream source: square wave (+/-12000, 64 samples) + noise.
    (* MARK_DEBUG = "TRUE" *) logic [15:0] s_tdata;
    (* MARK_DEBUG = "TRUE" *) logic s_tvalid;
    (* MARK_DEBUG = "TRUE" *) wire s_tready;
    logic [15:0] lfsr = 16'hACE1;
    logic [5:0] phase;
    always_ff @(posedge clk) begin
        if (!aresetn) begin
            s_tvalid <= 1'b0; phase <= 6'd0; s_tdata <= 16'd0;
        end else if (!s_tvalid || s_tready) begin
            lfsr <= {lfsr[14:0],
                     lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
            phase <= phase + 6'd1;
            s_tdata <= (phase[5] ? 16'sd12000 : -16'sd12000)
                       + {{6{lfsr[9]}}, lfsr[9:0]};
            s_tvalid <= 1'b1;
        end
    end

    // AXI4-Stream sink: ready on three cycles of four, from a free-running
    // counter so it never waits for the source (no deadlock).
    logic [26:0] beat = 27'd0;
    always_ff @(posedge clk) beat <= beat + 27'd1;
    (* MARK_DEBUG = "TRUE" *) wire [15:0] m_tdata;
    (* MARK_DEBUG = "TRUE" *) wire m_tvalid;
    (* MARK_DEBUG = "TRUE" *) wire m_tready = beat[1] | beat[0];
    wire m_tlast;

    fir_axis core (
        .aclk(clk), .aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid),
        .s_axi_awready(awready), .s_axi_wdata(32'd1),
        .s_axi_wstrb(4'b0001), .s_axi_wvalid(wvalid),
        .s_axi_wready(wready), .s_axi_bresp(bresp),
        .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid),
        .s_axi_arready(arready), .s_axi_rdata(rdata),
        .s_axi_rresp(rresp), .s_axi_rvalid(rvalid),
        .s_axi_rready(rready),
        .s_axis_tdata(s_tdata), .s_axis_tlast(1'b0),
        .s_axis_tvalid(s_tvalid), .s_axis_tready(s_tready),
        .m_axis_tdata(m_tdata), .m_axis_tlast(m_tlast),
        .m_axis_tvalid(m_tvalid), .m_axis_tready(m_tready));

    wire unused_last = m_tlast;
    assign led = {saturated, enabled, beat[26]};
endmodule
`default_nettype wire
