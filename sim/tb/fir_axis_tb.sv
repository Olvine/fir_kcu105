// VER: requirement-derived checks for fir_axis (see fir_axis_requirements.json).
// Expected outputs come from an independent direct-form model in this file.
`timescale 1ns/1ps
`default_nettype none
module fir_axis_tb;
    reg clk = 0, aresetn = 0;
    always #5 clk = ~clk;
    wire aclk = clk;  // AXI clock name; traces use the common clk lane.
    // AXI4-Lite manager signals.
    reg  [5:0]  s_axi_awaddr = 0, s_axi_araddr = 0;
    reg         s_axi_awvalid = 0, s_axi_wvalid = 0, s_axi_bready = 0;
    reg         s_axi_arvalid = 0, s_axi_rready = 0;
    reg  [31:0] s_axi_wdata = 0;
    reg  [3:0]  s_axi_wstrb = 0;
    wire        s_axi_awready, s_axi_wready, s_axi_bvalid;
    wire        s_axi_arready, s_axi_rvalid;
    wire [1:0]  s_axi_bresp, s_axi_rresp;
    wire [31:0] s_axi_rdata;
    // AXI4-Stream source and sink signals.
    reg  [15:0] s_axis_tdata = 0;
    reg         s_axis_tlast = 0, s_axis_tvalid = 0, m_axis_tready = 0;
    wire        s_axis_tready, m_axis_tvalid, m_axis_tlast;
    wire [15:0] m_axis_tdata;
    fir_axis dut(.*);

    integer checks = 0;
    task check(input condition, input [8*48-1:0] what);
        begin
            if (!condition) $fatal(1, "check %0d failed: %0s", checks, what);
            checks = checks + 1;
        end
    endtask

    // ---------------- Requirement model: y = sat16(round(sum c*x >>> 15)).
    integer coef_model [0:7];
    integer history [0:7];  // Last accepted inputs, newest first.
    function integer model_output(input integer dummy);
        integer k;
        reg signed [63:0] sum;
        begin
            sum = 0;
            for (k = 0; k < 8; k = k + 1)
                sum = sum + history[k] * coef_model[k];
            sum = (sum + 16384) >>> 15;
            model_output = sum > 32767 ? 32767 : sum < -32768 ? -32768 : sum;
        end
    endfunction
    integer expected [0:255];
    reg     expected_last [0:255];
    integer sent = 0, received = 0;

    // Source: present queued samples at the falling edge; hold until taken.
    integer source_data [0:255];
    reg     source_last [0:255];
    integer queued = 0, next = 0;
    always @(posedge aclk) if (s_axis_tvalid && s_axis_tready) begin
        for (integer k = 7; k > 0; k = k - 1) history[k] = history[k - 1];
        history[0] = $signed(s_axis_tdata);
        expected[sent] = model_output(0);
        expected_last[sent] = s_axis_tlast;
        sent = sent + 1;
        next = next + 1;
    end
    always @(negedge aclk) begin
        s_axis_tvalid <= next < queued;
        s_axis_tdata  <= source_data[next];
        s_axis_tlast  <= source_last[next];
    end

    // Sink: a ready pattern with stalls; check every transfer and that a
    // stalled output holds its data (AXI4-Stream stability rule).
    localparam [7:0] STALLS = 8'b0010_0101;  // Ready on 3 of 8 cycles.
    reg stall_mode = 0;
    reg [2:0] cycle = 0;
    reg [15:0] held_data;
    reg held_valid = 0, held_last;
    integer stalled_edges = 0;
    always @(negedge aclk) begin
        m_axis_tready <= stall_mode ? STALLS[cycle] : 1'b1;
        cycle <= cycle + 3'd1;
    end
    always @(posedge aclk) if (aresetn) begin
        if (held_valid)
            check(m_axis_tvalid && m_axis_tdata == held_data
                  && m_axis_tlast == held_last, "stalled output held");
        held_valid = m_axis_tvalid && !m_axis_tready;
        if (held_valid) stalled_edges = stalled_edges + 1;
        held_data = m_axis_tdata;
        held_last = m_axis_tlast;
        if (m_axis_tvalid && m_axis_tready) begin
            check($signed(m_axis_tdata) == expected[received], "output value");
            check(m_axis_tlast == expected_last[received], "output tlast");
            received = received + 1;
        end
    end

    // ---------------- AXI4-Lite manager tasks.
    task axi_write(input [5:0] addr, input [31:0] data, input [3:0] strb,
                   input [1:0] want);
        begin
            @(negedge aclk);
            s_axi_awaddr <= addr; s_axi_awvalid <= 1;
            s_axi_wdata <= data; s_axi_wstrb <= strb; s_axi_wvalid <= 1;
            s_axi_bready <= 1;
            @(posedge aclk);
            while (!(s_axi_awready && s_axi_wready)) @(posedge aclk);
            @(negedge aclk);
            s_axi_awvalid <= 0; s_axi_wvalid <= 0;
            while (!s_axi_bvalid) @(posedge aclk);
            check(s_axi_bresp == want, "write response");
            @(negedge aclk);
            s_axi_bready <= 0;
        end
    endtask
    task axi_read(input [5:0] addr, input [31:0] want_data, input [1:0] want);
        begin
            @(negedge aclk);
            s_axi_araddr <= addr; s_axi_arvalid <= 1; s_axi_rready <= 1;
            @(posedge aclk);
            while (!s_axi_arready) @(posedge aclk);
            @(negedge aclk);
            s_axi_arvalid <= 0;
            while (!s_axi_rvalid) @(posedge aclk);
            check(s_axi_rresp == want && s_axi_rdata == want_data, "read");
            @(negedge aclk);
            s_axi_rready <= 0;
        end
    endtask
    task set_coefs(input integer c0, c1, c2, c3, c4, c5, c6, c7);
        integer k;
        begin
            coef_model[0] = c0; coef_model[1] = c1; coef_model[2] = c2;
            coef_model[3] = c3; coef_model[4] = c4; coef_model[5] = c5;
            coef_model[6] = c6; coef_model[7] = c7;
            for (k = 0; k < 8; k = k + 1)
                axi_write(6'h10 + 4 * k, coef_model[k], 4'b0011, 2'b00);
        end
    endtask
    task clear_filter(input enable);
        integer k;
        begin
            axi_write(6'h00, {30'd0, 1'b1, enable}, 4'b0001, 2'b00);
            for (k = 0; k < 8; k = k + 1) history[k] = 0;
        end
    endtask
    task queue(input integer value, input last);
        begin
            source_data[queued] = value;
            source_last[queued] = last;
            queued = queued + 1;
        end
    endtask
    task drain;
        begin
            while (received < sent || next < queued) @(posedge aclk);
            repeat (3) @(posedge aclk);
        end
    endtask

    integer k;
    initial begin
        $dumpfile("trace.vcd"); $dumpvars(0, fir_axis_tb);
        for (k = 0; k < 8; k = k + 1) begin
            history[k] = 0; coef_model[k] = 4096;
        end
        repeat (3) @(posedge aclk);
        @(negedge aclk) aresetn = 1;
        // 1. Reset values, identity and error responses.
        axi_read(6'h08, 32'h4649_5208, 2'b00);
        axi_read(6'h00, 32'd0, 2'b00);
        axi_read(6'h10, 32'h0000_1000, 2'b00);
        axi_write(6'h0C, 32'd1, 4'b1111, 2'b10);
        axi_write(6'h04, 32'd1, 4'b1111, 2'b10);
        axi_read(6'h3C, 32'd0, 2'b10);
        check(!s_axis_tready, "disabled: not ready");
        // 2. Byte strobes: only the low byte of COEF7 changes.
        axi_write(6'h2C, 32'h0000_7FAB, 4'b0001, 2'b00);
        axi_read(6'h2C, 32'h0000_10AB, 2'b00);
        // 3. Impulse response: an impulse of 0.5 returns c/2, rounded.
        set_coefs(4096, -2048, 1024, 3000, -500, 7, 0, 16384);
        clear_filter(1);
        queue(16384, 0);
        for (k = 0; k < 9; k = k + 1) queue(0, k == 8);
        drain;
        // 4. Backpressure and TLAST: moving average of a ramp, sink stalls.
        set_coefs(4096, 4096, 4096, 4096, 4096, 4096, 4096, 4096);
        clear_filter(1);
        stall_mode = 1;
        for (k = 1; k <= 24; k = k + 1) queue(1000 * k, k % 8 == 0);
        drain;
        check(received == sent, "every accepted sample returned");
        check(stalled_edges > 20, "the sink really stalled the output");
        stall_mode = 0;
        // 5. Saturation in both directions sets the sticky status bit.
        set_coefs(32767, 32767, 32767, 32767, 32767, 32767, 32767, 32767);
        clear_filter(1);
        for (k = 0; k < 8; k = k + 1) queue(32767, 0);
        for (k = 0; k < 8; k = k + 1) queue(-32768, k == 7);
        drain;
        axi_read(6'h04, 32'd1, 2'b00);
        clear_filter(1);
        axi_read(6'h04, 32'd0, 2'b00);
        // 6. Disable: the input stops being ready.
        axi_write(6'h00, 32'd0, 4'b0001, 2'b00);
        repeat (2) @(posedge aclk);
        check(!s_axis_tready, "disable drops tready");
        check(received == sent, "no output lost");
        $display("FACTORY_PASS checks=%0d", checks);
        $finish;
    end
    initial begin #200000; $fatal(1, "watchdog timeout"); end
endmodule
`default_nettype wire
