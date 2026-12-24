`timescale 1ns/1ps

module tb_fpga_top_integration;

    logic        CLK100MHZ;
    logic        BTNC;
    logic        BTNU;
    logic        BTNL;
    logic        BTNR;
    logic [15:0] SW;
    logic [15:0] LED;
    logic [6:0]  SEG;
    logic        DP;
    logic [7:0]  AN;
    logic        JA1;
    logic        JA2;

    integer pass_count;
    integer fail_count;

    fpga_top dut (
        .CLK100MHZ (CLK100MHZ),
        .BTNC      (BTNC),
        .BTNU      (BTNU),
        .BTNL      (BTNL),
        .BTNR      (BTNR),
        .SW        (SW),
        .LED       (LED),
        .SEG       (SEG),
        .DP        (DP),
        .AN        (AN),
        .JA1       (JA1),
        .JA2       (JA2)
    );

    initial CLK100MHZ = 1'b0;
    always #5 CLK100MHZ = ~CLK100MHZ;

    task automatic check(input string name, input logic condition);
        if (condition) begin
            pass_count++;
            $display("  [PASS] %s", name);
        end
        else begin
            fail_count++;
            $display("  [FAIL] %s", name);
            $fatal(1);
        end
    endtask

    task automatic pulse_internal_send;
        begin
            force dut.btn_send = 1'b1;
            @(posedge CLK100MHZ);
            release dut.btn_send;
            @(posedge CLK100MHZ);
        end
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;

        BTNC = 1'b1;
        BTNU = 1'b0;
        BTNL = 1'b0;
        BTNR = 1'b0;
        SW   = 16'd0;
        JA2  = 1'b1;

        repeat (5) @(posedge CLK100MHZ);
        check("reset asserts internal reset_n low", dut.reset_n == 1'b0);

        BTNC = 1'b0;
        repeat (3) @(posedge CLK100MHZ);
        check("reset releases synchronously", dut.reset_n == 1'b1);

        SW[12:9] = 4'hF;
        SW[8:0]  = 9'h1FF;
        force dut.id_upper = 2'b11;
        #1;
        check("DLC switch value is clamped to 8", dut.tx_dlc == 4'd8);
        check("illegal standard ID range is avoided", dut.tx_identifier[10:4] != 7'b1111111);
        release dut.id_upper;

        SW = 16'd0;
        SW[14] = 1'b1;
        SW[12:9] = 4'd1;
        SW[8:0] = 9'h123;
        pulse_internal_send();
        check("listen-only blocks FPGA TX request", dut.tx_request == 1'b0 && dut.tx_pending == 1'b0);

        SW = 16'd0;
        SW[15] = 1'b1;
        SW[12:9] = 4'd1;
        SW[8:0] = 9'h123;

        fork
            wait (dut.bus_idle);
            begin
                #100_000;
                $fatal(1, "bus idle timeout");
            end
        join_any
        disable fork;

        pulse_internal_send();

        fork
            wait (dut.tx_success_count == 8'd1);
            begin
                #500_000;
                $fatal(1, "loopback TX timeout");
            end
        join_any
        disable fork;

        check("loopback send reaches MAC TX success counter", dut.tx_success_count == 8'd1);
        check("loopback send latches TX success LED", LED[3] == 1'b1);
        check("CAN TX pin returns recessive after frame", JA1 == 1'b1);
        check("display outputs are driven active-low values", !$isunknown({SEG, DP, AN}));

        $display(">>> FPGA TOP INTEGRATION TEST PASSED <<<");
        $finish;
    end

endmodule
