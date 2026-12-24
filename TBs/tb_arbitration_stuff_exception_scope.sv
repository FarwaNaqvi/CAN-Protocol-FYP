module tb_arbitration_stuff_exception_scope;

    logic        clock;
    logic        reset_n;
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

    integer pass_count;
    integer fail_count;
    integer early_stuff_seen;
    integer before_rtr_seen;

    localparam [3:0] ID  = 4'd2;
    localparam [3:0] RTR = 4'd3;

    can_tx dut (
        .clock                   (clock),
        .reset_n                 (reset_n),
        .tx_request              (tx_request),
        .can_rx_sync             (can_rx_sync),
        .bus_idle                (bus_idle),
        .sample_point            (sample_point),
        .bit_start               (bit_start),
        .identifier              (identifier),
        .rtr                     (rtr),
        .dlc                     (dlc),
        .data                    (data),
        .bit_error               (bit_error),
        .arbitration_lost        (arbitration_lost),
        .error_passive           (error_passive),
        .error_frame_active      (error_frame_active),
        .error_frame_done        (error_frame_done),
        .tx_bit                  (tx_bit),
        .tx_active               (tx_active),
        .tx_done                 (tx_done),
        .tx_success              (tx_success),
        .stuffing_active         (stuffing_active),
        .ack_error               (ack_error),
        .form_error              (form_error),
        .arbitration_stuff_error (arbitration_stuff_error),
        .stuff_bit               (stuff_bit),
        .current_state           (current_state)
    );

    initial begin
        clock = 1'b0;
        forever #5 clock = ~clock;
    end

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

    task tick_bit;
        begin
            bit_start = 1'b1;
            @(posedge clock);
            bit_start = 1'b0;
            repeat (3) @(posedge clock);
        end
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;
        early_stuff_seen = 0;
        before_rtr_seen = 0;

        reset_n = 1'b0;
        tx_request = 1'b0;
        can_rx_sync = 1'b0;
        bus_idle = 1'b1;
        sample_point = 1'b0;
        bit_start = 1'b0;
        identifier = 11'h020;
        rtr = 1'b0;
        dlc = 4'd0;
        data = 64'd0;
        bit_error = 1'b0;
        arbitration_lost = 1'b0;
        error_passive = 1'b0;
        error_frame_active = 1'b0;
        error_frame_done = 1'b0;

        repeat (3) @(posedge clock);
        reset_n = 1'b1;
        repeat (2) @(posedge clock);

        tx_request = 1'b1;
        tick_bit();
        tx_request = 1'b0;

        repeat (80) begin
            tick_bit();
            if (stuff_bit && tx_bit && current_state == ID) begin
                early_stuff_seen++;
                check("identifier-field stuff bit is not exception 2", arbitration_stuff_error == 1'b0);
            end
            if (stuff_bit && tx_bit && current_state == RTR) begin
                before_rtr_seen++;
                check("stuff bit before RTR is exception 2", arbitration_stuff_error == 1'b1);
            end
        end

        check("saw earlier identifier stuff bit", early_stuff_seen > 0);
        check("saw stuff bit immediately before RTR", before_rtr_seen > 0);

        if (fail_count == 0) begin
            $display(">>> ARBITRATION STUFF EXCEPTION SCOPE TEST PASSED <<<");
        end
        else begin
            $display(">>> ARBITRATION STUFF EXCEPTION SCOPE TEST FAILED: %0d failures <<<", fail_count);
        end
        $finish;
    end

endmodule
