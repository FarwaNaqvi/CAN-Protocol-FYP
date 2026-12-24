`timescale 1ns/1ps

module tb_error_frame_alignment;

    localparam CLK_PERIOD = 20;

    logic clock, reset_n, enable;
    logic sample_point, bit_start;
    logic can_rx_sync;
    logic overload_trigger, error_trigger, error_passive;
    logic sending_error_flag, error_frame_active, error_frame_done, error_tx;
    logic dominant_after_error_flag, prolonged_error_flag;
    logic dominant_during_passive_flag, error_delimiter_form_error;

    initial clock = 1'b0;
    always #(CLK_PERIOD/2) clock = ~clock;

    error_frame_generator dut (
        .clock(clock),
        .reset_n(reset_n),
        .enable(enable),
        .sample_point(sample_point),
        .bit_start(bit_start),
        .can_rx_sync(can_rx_sync),
        .overload_trigger(overload_trigger),
        .error_trigger(error_trigger),
        .error_passive(error_passive),
        .sending_error_flag(sending_error_flag),
        .error_frame_active(error_frame_active),
        .error_frame_done(error_frame_done),
        .error_tx(error_tx),
        .dominant_after_error_flag(dominant_after_error_flag),
        .prolonged_error_flag(prolonged_error_flag),
        .dominant_during_passive_flag(dominant_during_passive_flag),
        .error_delimiter_form_error(error_delimiter_form_error)
    );

    task automatic check(string name, logic cond);
        if (cond)
            $display("  [PASS] %s", name);
        else begin
            $display("  [FAIL] %s", name);
            $fatal(1);
        end
    endtask

    initial begin
        reset_n          = 1'b0;
        enable           = 1'b0;
        sample_point     = 1'b0;
        bit_start        = 1'b0;
        can_rx_sync      = 1'b1;
        overload_trigger = 1'b0;
        error_trigger    = 1'b0;
        error_passive    = 1'b0;

        repeat (3) @(posedge clock);
        reset_n = 1'b1;
        enable  = 1'b1;
        repeat (2) @(posedge clock);

        error_trigger = 1'b1;
        @(posedge clock);
        error_trigger = 1'b0;

        #1;
        check("error request is latched without mid-bit flag", error_frame_active === 1'b0);
        check("bus drive remains recessive before bit_start", error_tx === 1'b1);

        bit_start = 1'b1;
        @(posedge clock);
        bit_start = 1'b0;

        #1;
        check("error flag starts on bit_start", error_frame_active === 1'b1);
        check("active error flag drives dominant", error_tx === 1'b0);
        check("sending_error_flag asserted on aligned flag", sending_error_flag === 1'b1);

        $display(">>> ERROR FRAME ALIGNMENT TEST PASSED <<<");
        #100;
        $finish;
    end

endmodule
