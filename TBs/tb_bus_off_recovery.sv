`timescale 1ns/1ps

module tb_bus_off_recovery;

    logic       clock;
    logic       reset_n;
    logic       enable;
    logic       sample_point;
    logic       can_rx_sync;
    logic       tx_active;
    logic       bit_error;
    logic       stuff_error;
    logic       crc_error;
    logic       form_error;
    logic       ack_error;
    logic       dominant_after_error_flag;
    logic       dominant_during_passive_flag;
    logic       arbitration_stuff_error;
    logic       bit_error_during_flag;
    logic       prolonged_error_flag;
    logic       error_frame_done;
    logic       tx_success;
    logic       rx_success;
    logic       error_active;
    logic       error_passive;
    logic       bus_off;
    logic [8:0] tec;
    logic [8:0] rec;
    logic       error_trigger;

    integer pass_count;
    integer fail_count;
    integer i;
    integer j;

    error_state_manager dut (
        .clock(clock), .reset_n(reset_n), .enable(enable),
        .sample_point(sample_point), .can_rx_sync(can_rx_sync),
        .tx_active(tx_active), .bit_error(bit_error), .stuff_error(stuff_error),
        .crc_error(crc_error), .form_error(form_error), .ack_error(ack_error),
        .dominant_after_error_flag(dominant_after_error_flag),
        .dominant_during_passive_flag(dominant_during_passive_flag),
        .arbitration_stuff_error(arbitration_stuff_error),
        .bit_error_during_flag(bit_error_during_flag),
        .prolonged_error_flag(prolonged_error_flag),
        .error_frame_done(error_frame_done), .tx_success(tx_success),
        .rx_success(rx_success), .error_active(error_active),
        .error_passive(error_passive), .bus_off(bus_off),
        .tec(tec), .rec(rec), .error_trigger(error_trigger)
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

    task pulse_tx_error;
        begin
            tx_active = 1'b1;
            bit_error = 1'b1;
            @(posedge clock);
            bit_error = 1'b0;
            @(posedge clock);
        end
    endtask

    task pulse_recessive_sample;
        begin
            can_rx_sync = 1'b1;
            sample_point = 1'b1;
            @(posedge clock);
            sample_point = 1'b0;
            @(posedge clock);
        end
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;

        reset_n = 1'b0;
        enable = 1'b0;
        sample_point = 1'b0;
        can_rx_sync = 1'b1;
        tx_active = 1'b0;
        bit_error = 1'b0;
        stuff_error = 1'b0;
        crc_error = 1'b0;
        form_error = 1'b0;
        ack_error = 1'b0;
        dominant_after_error_flag = 1'b0;
        dominant_during_passive_flag = 1'b0;
        arbitration_stuff_error = 1'b0;
        bit_error_during_flag = 1'b0;
        prolonged_error_flag = 1'b0;
        error_frame_done = 1'b0;
        tx_success = 1'b0;
        rx_success = 1'b0;

        repeat (3) @(posedge clock);
        reset_n = 1'b1;
        enable = 1'b1;
        repeat (2) @(posedge clock);

        for (i = 0; i < 32; i = i + 1) begin
            pulse_tx_error();
        end
        repeat (3) @(posedge clock);

        check("TEC reached bus-off threshold", tec >= 9'd256);
        check("node entered bus-off", bus_off === 1'b1);

        tx_active = 1'b0;
        for (i = 0; i < 128; i = i + 1) begin
            for (j = 0; j < 11; j = j + 1) begin
                pulse_recessive_sample();
            end
        end
        repeat (3) @(posedge clock);

        check("node recovered to error-active", error_active === 1'b1);
        check("bus-off cleared after 128 x 11 recessive bits", bus_off === 1'b0);
        check("TEC cleared after bus-off recovery", tec == 9'd0);
        check("REC cleared after bus-off recovery", rec == 9'd0);

        if (fail_count == 0) begin
            $display(">>> BUS-OFF RECOVERY TEST PASSED <<<");
        end
        else begin
            $display(">>> BUS-OFF RECOVERY TEST FAILED: %0d failures <<<", fail_count);
        end
        $finish;
    end

endmodule
