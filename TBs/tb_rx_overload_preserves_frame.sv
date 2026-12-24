module tb_rx_overload_preserves_frame;

    logic        clock;
    logic        reset_n;
    logic        rx_request;
    logic        sample_point;
    logic        bit_start;
    logic        can_rx_sync;
    logic        sof_detected;
    logic        error_frame_done;
    logic [10:0] rx_identifier;
    logic        rx_rtr;
    logic [3:0]  rx_dlc;
    logic [63:0] rx_data;
    logic [14:0] rx_crc;
    logic        rx_active;
    logic        rx_done;
    logic        rx_success;
    logic        ack_tx;
    logic        destuffing_active;
    logic        overload_active;
    logic        crc_error;
    logic        form_error;
    logic        stuff_error;
    logic [3:0]  current_state;

    integer pass_count;
    integer fail_count;

    can_rx dut (
        .clock              (clock),
        .reset_n            (reset_n),
        .rx_request         (rx_request),
        .sample_point       (sample_point),
        .bit_start          (bit_start),
        .can_rx_sync        (can_rx_sync),
        .sof_detected       (sof_detected),
        .error_frame_done   (error_frame_done),
        .rx_identifier      (rx_identifier),
        .rx_rtr             (rx_rtr),
        .rx_dlc             (rx_dlc),
        .rx_data            (rx_data),
        .rx_crc             (rx_crc),
        .rx_active          (rx_active),
        .rx_done            (rx_done),
        .rx_success         (rx_success),
        .ack_tx             (ack_tx),
        .destuffing_active  (destuffing_active),
        .overload_active    (overload_active),
        .crc_error          (crc_error),
        .form_error         (form_error),
        .stuff_error        (stuff_error),
        .current_state      (current_state)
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

    task tick(input logic sample, input logic start, input logic bus);
        begin
            sample_point = sample;
            bit_start = start;
            can_rx_sync = bus;
            @(posedge clock);
            #1;
            sample_point = 1'b0;
            bit_start = 1'b0;
        end
    endtask

    initial begin
        pass_count = 0;
        fail_count = 0;

        reset_n = 1'b0;
        rx_request = 1'b1;
        sample_point = 1'b0;
        bit_start = 1'b0;
        can_rx_sync = 1'b1;
        sof_detected = 1'b0;
        error_frame_done = 1'b0;

        repeat (3) @(posedge clock);
        reset_n = 1'b1;
        repeat (2) @(posedge clock);

        force dut.state = dut.EOF;
        force dut.eof_counter = 3'd6;
        force dut.crc_error_r = 1'b0;
        force dut.stuff_error_r = 1'b0;
        force dut.form_error_r = 1'b0;
        tick(1'b0, 1'b1, 1'b1);
        release dut.crc_error_r;
        release dut.stuff_error_r;
        release dut.form_error_r;

        check("receiver validates frame at last-but-one EOF bit", rx_success == 1'b1);

        force dut.state = dut.IFS;
        force dut.ifs_counter = 2'd1;
        tick(1'b1, 1'b0, 1'b0);
        check("dominant intermission bit requests overload", overload_active == 1'b1);
        check("overload does not erase completed RX frame", rx_success == 1'b1);

        release dut.state;
        release dut.eof_counter;
        release dut.ifs_counter;

        if (fail_count == 0) begin
            $display(">>> RX OVERLOAD PRESERVES FRAME TEST PASSED <<<");
        end
        else begin
            $display(">>> RX OVERLOAD PRESERVES FRAME TEST FAILED: %0d failures <<<", fail_count);
        end
        $finish;
    end

endmodule
