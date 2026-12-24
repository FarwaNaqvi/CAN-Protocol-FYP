`timescale 1ns/1ps

module tb_tx_error_passive_suspend;

    localparam CLK_PERIOD = 20;
    localparam [3:0] TX_SUSPEND = 4'd13;
    localparam [3:0] TX_COMPLETE = 4'd12;

    logic        clock, reset_n;
    logic        tx_request;
    logic        can_rx_sync;
    logic        bus_idle;
    logic        sample_point;
    logic        bit_start;
    logic [10:0] identifier;
    logic        rtr;
    logic [3:0]  dlc;
    logic [63:0] data;
    logic        bit_error;
    logic        arbitration_lost;
    logic        error_passive;
    logic        error_frame_active;
    logic        error_frame_done;
    logic        tx_bit;
    logic        tx_active;
    logic        tx_done;
    logic        tx_success;
    logic        stuffing_active;
    logic        ack_error;
    logic        form_error;
    logic        arbitration_stuff_error;
    logic        stuff_bit;
    logic [3:0]  current_state;

    initial clock = 1'b0;
    always #(CLK_PERIOD/2) clock = ~clock;

    can_tx dut (
        .clock(clock),
        .reset_n(reset_n),
        .tx_request(tx_request),
        .can_rx_sync(can_rx_sync),
        .bus_idle(bus_idle),
        .sample_point(sample_point),
        .bit_start(bit_start),
        .identifier(identifier),
        .rtr(rtr),
        .dlc(dlc),
        .data(data),
        .bit_error(bit_error),
        .arbitration_lost(arbitration_lost),
        .error_passive(error_passive),
        .error_frame_active(error_frame_active),
        .error_frame_done(error_frame_done),
        .tx_bit(tx_bit),
        .tx_active(tx_active),
        .tx_done(tx_done),
        .tx_success(tx_success),
        .stuffing_active(stuffing_active),
        .ack_error(ack_error),
        .form_error(form_error),
        .arbitration_stuff_error(arbitration_stuff_error),
        .stuff_bit(stuff_bit),
        .current_state(current_state)
    );

    always_comb begin
        can_rx_sync = 1'b1;
        if (current_state == 4'd8 && dut.ack_counter == 2'd0)
            can_rx_sync = 1'b0;
    end

    task automatic check(string name, logic cond);
        if (cond)
            $display("  [PASS] %s", name);
        else begin
            $display("  [FAIL] %s", name);
            $fatal(1);
        end
    endtask

    task automatic drive_bit_time();
        bit_start = 1'b1;
        @(posedge clock);
        bit_start = 1'b0;
        @(posedge clock);
        sample_point = 1'b1;
        @(posedge clock);
        sample_point = 1'b0;
        @(posedge clock);
    endtask

    initial begin
        reset_n            = 1'b0;
        tx_request         = 1'b0;
        bus_idle           = 1'b1;
        sample_point       = 1'b0;
        bit_start          = 1'b0;
        identifier         = 11'h123;
        rtr                = 1'b0;
        dlc                = 4'd0;
        data               = 64'h0;
        bit_error          = 1'b0;
        arbitration_lost   = 1'b0;
        error_passive      = 1'b1;
        error_frame_active = 1'b0;
        error_frame_done   = 1'b0;

        repeat (4) @(posedge clock);
        reset_n = 1'b1;
        repeat (2) @(posedge clock);

        tx_request = 1'b1;
        drive_bit_time();
        tx_request = 1'b0;

        for (int i = 0; i < 140 && current_state != TX_SUSPEND; i++) begin
            drive_bit_time();
        end

        check("TX enters suspend after intermission", current_state == TX_SUSPEND);
        check("first suspend bit is recessive", tx_bit === 1'b1);
        check("TX not done at start of suspend", tx_done === 1'b0);
        check("suspend counter starts at one", dut.suspend_counter == 4'd1);

        for (int i = 0; i < 7; i++) begin
            drive_bit_time();
            check("still suspending through 8 recessive bits", current_state == TX_SUSPEND);
            check("suspend bit remains recessive", tx_bit === 1'b1);
        end

        check("suspend counter reached eight", dut.suspend_counter == 4'd8);
        check("TX still not complete until after 8th suspend bit", tx_done === 1'b0);

        bit_start = 1'b1;
        @(posedge clock);
        bit_start = 1'b0;
        #1;
        check("TX completes after suspend transmission", current_state == TX_COMPLETE);
        check("successful frame remains successful", tx_success === 1'b1);

        $display(">>> ERROR-PASSIVE SUSPEND TEST PASSED <<<");
        #100;
        $finish;
    end

endmodule
