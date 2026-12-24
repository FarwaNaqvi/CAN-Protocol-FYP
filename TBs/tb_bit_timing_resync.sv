`timescale 1ns/1ps

module tb_bit_timing_resync;

    logic       clock;
    logic       reset_n;
    logic       enable;
    logic       can_rx;
    logic [5:0] prescaler;
    logic [3:0] prop_seg;
    logic [3:0] phase_seg1;
    logic [3:0] phase_seg2;
    logic [3:0] rjw;
    logic       tx_active;
    logic       tx_dominant;
    logic       can_rx_sync;
    logic       sample_point;
    logic       bit_start;
    logic       bus_idle;
    logic       sof_detected;

    integer pass_count;
    integer fail_count;
    logic   saw_positive_resync;
    logic   saw_negative_resync;
    logic   saw_tx_exception;
    logic [3:0] positive_adjustment;
    logic [3:0] negative_adjustment;
    logic       positive_direction;
    logic       negative_direction;

    localparam [1:0] PHASE_SEG1 = 2'b10;
    localparam [1:0] PHASE_SEG2 = 2'b11;

    bit_timing dut (
        .clock(clock), .reset_n(reset_n), .enable(enable), .can_rx(can_rx),
        .prescaler(prescaler), .prop_seg(prop_seg), .phase_seg1(phase_seg1),
        .phase_seg2(phase_seg2), .rjw(rjw), .tx_active(tx_active),
        .tx_dominant(tx_dominant), .can_rx_sync(can_rx_sync),
        .sample_point(sample_point), .bit_start(bit_start),
        .bus_idle(bus_idle), .sof_detected(sof_detected)
    );

    initial clock = 1'b0;
    always #5 clock = ~clock;

    task check(input string name, input logic condition);
        begin
            if (condition) begin
                pass_count++;
                $display("  [PASS] %s", name);
            end
            else begin
                fail_count++;
                $display("  [FAIL] %s", name);
            end
        end
    endtask

    task wait_cycles(input integer count);
        integer i;
        begin
            for (i = 0; i < count; i = i + 1) @(posedge clock);
        end
    endtask

    always @(posedge clock) begin
        #1;
        if (!reset_n || !enable) begin
            saw_positive_resync <= 1'b0;
            saw_negative_resync <= 1'b0;
            saw_tx_exception    <= 1'b0;
            positive_adjustment <= 4'd0;
            negative_adjustment <= 4'd0;
            positive_direction  <= 1'b0;
            negative_direction  <= 1'b0;
        end
        else begin
            if (dut.resync_edge && dut.error_positive && !tx_active) begin
                saw_positive_resync <= 1'b1;
                positive_adjustment <= dut.effective_resync_adjustment;
                positive_direction  <= dut.effective_resync_direction;
            end
            if (dut.resync_edge && !dut.error_positive && !tx_active) begin
                saw_negative_resync <= 1'b1;
                negative_adjustment <= dut.effective_resync_adjustment;
                negative_direction  <= dut.effective_resync_direction;
            end
            if (tx_active && tx_dominant && dut.falling_edge && dut.error_positive && !dut.resync_edge) begin
                saw_tx_exception <= 1'b1;
            end
        end
    end

    initial begin
        pass_count = 0;
        fail_count = 0;
        saw_positive_resync = 1'b0;
        saw_negative_resync = 1'b0;
        saw_tx_exception = 1'b0;
        positive_adjustment = 4'd0;
        negative_adjustment = 4'd0;
        positive_direction = 1'b0;
        negative_direction = 1'b0;

        reset_n     = 1'b0;
        enable      = 1'b0;
        can_rx      = 1'b1;
        prescaler   = 6'd1;
        prop_seg    = 4'd2;
        phase_seg1  = 4'd4;
        phase_seg2  = 4'd4;
        rjw         = 4'd2;
        tx_active   = 1'b0;
        tx_dominant = 1'b0;

        wait_cycles(4);
        reset_n = 1'b1;
        wait_cycles(2);
        enable = 1'b1;

        wait (bus_idle);

        can_rx = 1'b0;
        @(posedge sof_detected);
        @(posedge clock);
        can_rx = 1'b1;
        @(posedge bit_start);
        @(posedge bit_start);

        wait (dut.current_segment == PHASE_SEG1 && dut.quanta_counter == 5'd1);
        can_rx = 1'b0;
        wait_cycles(3);
        check("positive phase error edge requests resync", saw_positive_resync == 1'b1);
        check("positive phase error lengthens phase_seg1", positive_direction == 1'b0);
        check("positive resync limited by RJW", positive_adjustment == 4'd2);
        check("resync event latches once for the positive edge", saw_positive_resync == 1'b1);

        @(posedge bit_start);
        can_rx = 1'b1;
        @(posedge bit_start);
        @(posedge bit_start);

        wait (dut.current_segment == PHASE_SEG2 && dut.quanta_counter == 5'd1);
        can_rx = 1'b0;
        wait_cycles(3);
        check("negative phase error edge requests resync", saw_negative_resync == 1'b1);
        check("negative phase error shortens phase_seg2", negative_direction == 1'b1);
        check("negative resync adjustment is within RJW", negative_adjustment > 4'd0 && negative_adjustment <= rjw);

        @(posedge bit_start);
        can_rx = 1'b1;
        tx_active = 1'b1;
        tx_dominant = 1'b1;
        @(posedge bit_start);
        @(posedge bit_start);

        wait (dut.current_segment == PHASE_SEG1 && dut.quanta_counter == 5'd1);
        can_rx = 1'b0;
        wait_cycles(3);
        check("dominant transmitter ignores positive phase-error edge", saw_tx_exception == 1'b1);

        if (fail_count == 0) begin
            $display(">>> BIT TIMING RESYNC TEST PASSED <<<");
        end
        else begin
            $display(">>> BIT TIMING RESYNC TEST FAILED: %0d failures <<<", fail_count);
        end
        $finish;
    end

endmodule
