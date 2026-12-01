// SYN: 8-tap FIR filter: AXI4-Stream in and out, AXI4-Lite control.
// All outputs are registered; 16-bit registers use the low two bytes.
`default_nettype none
module fir_axis (
    input  wire         aclk, aresetn,
    // AXI4-Lite subordinate: control, status and coefficients.
    input  wire  [5:0]  s_axi_awaddr,
    input  wire         s_axi_awvalid,
    output logic        s_axi_awready,
    input  wire  [31:0] s_axi_wdata,
    input  wire  [3:0]  s_axi_wstrb,
    input  wire         s_axi_wvalid,
    output logic        s_axi_wready,
    output logic [1:0]  s_axi_bresp,
    output logic        s_axi_bvalid,
    input  wire         s_axi_bready,
    input  wire  [5:0]  s_axi_araddr,
    input  wire         s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0]  s_axi_rresp,
    output logic        s_axi_rvalid,
    input  wire         s_axi_rready,
    // AXI4-Stream subordinate: signed 16-bit input samples.
    input  wire  [15:0] s_axis_tdata,
    input  wire         s_axis_tlast,
    input  wire         s_axis_tvalid,
    output logic        s_axis_tready,
    // AXI4-Stream manager: signed 16-bit filtered samples.
    output logic [15:0] m_axis_tdata,
    output logic        m_axis_tlast,
    output logic        m_axis_tvalid,
    input  wire         m_axis_tready
);
    localparam logic [1:0] OKAY = 2'b00, SLVERR = 2'b10;
    localparam logic [31:0] ID = 32'h4649_5208;  // "FIR", 8 taps.
    localparam logic signed [15:0] DEFAULT_COEF = 16'sh1000;  // 1/8

    // Registers: CTRL 0x00, STATUS 0x04, ID 0x08, COEF0-7 0x10-0x2C.
    logic enable, clear, saturated;
    logic signed [15:0] coef [0:7];
    logic [3:0] wr_index, rd_index;
    assign wr_index = s_axi_awaddr[5:2];
    assign rd_index = s_axi_araddr[5:2];
    // Byte offsets and unused upper lanes are ignored by design.
    wire unused_bits = ^{s_axi_awaddr[1:0], s_axi_araddr[1:0],
                         s_axi_wdata[31:16], s_axi_wstrb[3:2]};

    // Write channel: accept AW and W together, one transfer at a time.
    wire write_go = s_axi_awvalid && s_axi_wvalid && !s_axi_awready
                    && !s_axi_bvalid;
    wire write_now = s_axi_awvalid && s_axi_awready
                     && s_axi_wvalid && s_axi_wready;
    wire write_ctrl = wr_index == 4'd0;
    wire write_coef = wr_index >= 4'd4 && wr_index <= 4'd11;
    wire [2:0] write_tap = 3'(wr_index - 4'd4);
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
            s_axi_bresp   <= OKAY;
            enable        <= 1'b0;
            clear         <= 1'b0;
            for (int k = 0; k < 8; k++) coef[k] <= DEFAULT_COEF;
        end else begin
            s_axi_awready <= write_go;
            s_axi_wready  <= write_go;
            clear         <= 1'b0;
            if (write_now) begin
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= (write_ctrl || write_coef) ? OKAY
                                                            : SLVERR;
                if (write_ctrl && s_axi_wstrb[0]) begin
                    enable <= s_axi_wdata[0];
                    clear  <= s_axi_wdata[1];  // Self-clearing pulse.
                end
                if (write_coef) begin
                    if (s_axi_wstrb[0])
                        coef[write_tap][7:0] <= s_axi_wdata[7:0];
                    if (s_axi_wstrb[1])
                        coef[write_tap][15:8] <= s_axi_wdata[15:8];
                end
            end else if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end
        end
    end

    // Read channel: registered data and response.
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rdata   <= 32'd0;
            s_axi_rresp   <= OKAY;
        end else begin
            s_axi_arready <= s_axi_arvalid && !s_axi_arready
                             && !s_axi_rvalid;
            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp  <= OKAY;
                case (rd_index)
                    4'd0: s_axi_rdata <= {31'd0, enable};
                    4'd1: s_axi_rdata <= {31'd0, saturated};
                    4'd2: s_axi_rdata <= ID;
                    4'd4, 4'd5, 4'd6, 4'd7, 4'd8, 4'd9, 4'd10, 4'd11:
                        s_axi_rdata <= 32'(coef[3'(rd_index - 4'd4)]);
                    default: begin
                        s_axi_rdata <= 32'd0;
                        s_axi_rresp <= SLVERR;
                    end
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end
        end
    end

    // ---------------- Datapath: delay line, products, adder tree.
    wire take = s_axis_tvalid && s_axis_tready;
    logic signed [15:0] taps [0:7];
    logic signed [31:0] prod [0:7];
    logic signed [32:0] sum2 [0:3];
    logic signed [33:0] sum4 [0:1];
    logic signed [34:0] acc;
    logic [4:0] valid;  // valid[k]: stage k holds a real sample.
    logic [4:0] last;
    always_ff @(posedge aclk) begin
        if (!aresetn || clear) begin
            for (int k = 0; k < 8; k++) taps[k] <= 16'sd0;
        end else if (take) begin
            taps[0] <= s_axis_tdata;
            for (int k = 1; k < 8; k++) taps[k] <= taps[k - 1];
        end
        for (int k = 0; k < 8; k++) prod[k] <= taps[k] * coef[k];
        for (int k = 0; k < 4; k++)
            sum2[k] <= 33'(prod[2 * k]) + 33'(prod[2 * k + 1]);
        for (int k = 0; k < 2; k++)
            sum4[k] <= 34'(sum2[2 * k]) + 34'(sum2[2 * k + 1]);
        acc <= 35'(sum4[0]) + 35'(sum4[1]);
        if (!aresetn) begin
            valid <= 5'd0;
            last  <= 5'd0;
        end else begin
            valid <= {valid[3:0], take};
            last  <= {last[3:0], take && s_axis_tlast};
        end
    end

    // Round half up, then saturate Q1.15 x Q1.15 sums back to 16 bits.
    wire signed [34:0] rounded = acc + 35'sd16384;
    wire signed [19:0] scaled = 20'(rounded >>> 15);
    wire too_high = scaled > 20'sd32767;
    wire too_low  = scaled < -20'sd32768;
    wire [15:0] result = too_high ? 16'h7FFF : too_low ? 16'h8000
                         : scaled[15:0];

    // ---------------- Output FIFO and registered input credits.
    logic [16:0] fifo [0:7];  // {tlast, tdata}
    logic [2:0] wr_ptr, rd_ptr;
    logic [3:0] count;    // Words in the FIFO.
    logic [3:0] credits;  // Free places: FIFO plus pipeline stages.
    wire push = valid[4];
    wire pop  = m_axis_tvalid && m_axis_tready;
    wire [3:0] credits_next = credits - {3'd0, take} + {3'd0, pop};
    assign m_axis_tvalid = count != 4'd0;
    assign m_axis_tdata  = fifo[rd_ptr][15:0];
    assign m_axis_tlast  = fifo[rd_ptr][16];
    always_ff @(posedge aclk) begin
        if (push) fifo[wr_ptr] <= {last[4], result};
        if (!aresetn) begin
            wr_ptr <= 3'd0;
            rd_ptr <= 3'd0;
            count <= 4'd0;
            credits <= 4'd8;
            s_axis_tready <= 1'b0;
            saturated <= 1'b0;
        end else begin
            wr_ptr <= wr_ptr + {2'd0, push};
            rd_ptr <= rd_ptr + {2'd0, pop};
            count <= count + {3'd0, push} - {3'd0, pop};
            credits <= credits_next;
            // Registered: no combinational path from m_axis_tready.
            s_axis_tready <= enable && credits_next != 4'd0;
            if (clear) saturated <= 1'b0;
            else if (push && (too_high || too_low)) saturated <= 1'b1;
        end
    end
endmodule
`default_nettype wire
