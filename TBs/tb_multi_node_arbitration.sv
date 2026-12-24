`timescale 1ns/1ps

module tb_multi_node_arbitration;

    localparam CLK_PERIOD = 20;
    localparam PRESCALER  = 6'd2;
    localparam PROP       = 4'd2;
    localparam PS1        = 4'd4;
    localparam PS2        = 4'd4;
    localparam RJW_VAL    = 4'd2;
    localparam TOTAL_TQ   = 1 + PROP + PS1 + PS2;
    localparam BIT_CLOCKS = PRESCALER * TOTAL_TQ;
    localparam BIT_NS     = BIT_CLOCKS * CLK_PERIOD;

    logic clock, reset_n;
    logic enable;
    logic [5:0] config_prescaler;
    logic [3:0] config_prop_seg, config_phase_seg1, config_phase_seg2, rjw;

    logic can_tx_a, can_tx_b;
    wire  can_bus;
    assign can_bus = can_tx_a & can_tx_b;

    logic tx_request_a, tx_request_b;
    logic [10:0] tx_identifier_a, tx_identifier_b;
    logic tx_rtr_a, tx_rtr_b;
    logic [3:0] tx_dlc_a, tx_dlc_b;
    logic [63:0] tx_data_a, tx_data_b;
    logic tx_active_a, tx_active_b;
    logic tx_done_a, tx_done_b;
    logic tx_success_a, tx_success_b;
    logic tx_arbitration_lost_a, tx_arbitration_lost_b;

    logic [10:0] rx_identifier_a, rx_identifier_b;
    logic rx_rtr_a, rx_rtr_b;
    logic [3:0] rx_dlc_a, rx_dlc_b;
    logic [63:0] rx_data_a, rx_data_b;
    logic [14:0] rx_crc_a, rx_crc_b;
    logic rx_active_a, rx_active_b;
    logic rx_done_a, rx_done_b;
    logic rx_success_a, rx_success_b;

    logic bus_idle_a, bus_idle_b;
    logic error_active_a, error_active_b;
    logic error_passive_a, error_passive_b;
    logic bus_off_a, bus_off_b;
    logic [8:0] tec_a, tec_b;
    logic [8:0] rec_a, rec_b;
    logic error_trigger_a, error_trigger_b;
    logic error_frame_active_a, error_frame_active_b;

    logic saw_a_success;
    logic saw_b_success;
    logic saw_b_lost;
    logic saw_b_rx_success;

    initial clock = 1'b0;
    always #(CLK_PERIOD/2) clock = ~clock;

    can_top node_a (
        .clock(clock), .reset_n(reset_n), .can_tx_pin(can_tx_a), .can_rx_pin(can_bus),
        .enable(enable), .config_prescaler(config_prescaler), .config_prop_seg(config_prop_seg),
        .config_phase_seg1(config_phase_seg1), .config_phase_seg2(config_phase_seg2), .rjw(rjw),
        .loopback(1'b0), .listen_only(1'b0),
        .tx_request(tx_request_a), .tx_identifier(tx_identifier_a), .tx_rtr(tx_rtr_a),
        .tx_dlc(tx_dlc_a), .tx_data(tx_data_a), .tx_active(tx_active_a),
        .tx_done(tx_done_a), .tx_success(tx_success_a), .tx_arbitration_lost(tx_arbitration_lost_a),
        .rx_request(1'b1), .rx_identifier(rx_identifier_a), .rx_rtr(rx_rtr_a),
        .rx_dlc(rx_dlc_a), .rx_data(rx_data_a), .rx_crc(rx_crc_a),
        .rx_active(rx_active_a), .rx_done(rx_done_a), .rx_success(rx_success_a),
        .bus_idle(bus_idle_a), .error_active(error_active_a), .error_passive(error_passive_a),
        .bus_off(bus_off_a), .tec(tec_a), .rec(rec_a), .error_trigger(error_trigger_a),
        .error_frame_active(error_frame_active_a)
    );

    can_top node_b (
        .clock(clock), .reset_n(reset_n), .can_tx_pin(can_tx_b), .can_rx_pin(can_bus),
        .enable(enable), .config_prescaler(config_prescaler), .config_prop_seg(config_prop_seg),
        .config_phase_seg1(config_phase_seg1), .config_phase_seg2(config_phase_seg2), .rjw(rjw),
        .loopback(1'b0), .listen_only(1'b0),
        .tx_request(tx_request_b), .tx_identifier(tx_identifier_b), .tx_rtr(tx_rtr_b),
        .tx_dlc(tx_dlc_b), .tx_data(tx_data_b), .tx_active(tx_active_b),
        .tx_done(tx_done_b), .tx_success(tx_success_b), .tx_arbitration_lost(tx_arbitration_lost_b),
        .rx_request(1'b1), .rx_identifier(rx_identifier_b), .rx_rtr(rx_rtr_b),
        .rx_dlc(rx_dlc_b), .rx_data(rx_data_b), .rx_crc(rx_crc_b),
        .rx_active(rx_active_b), .rx_done(rx_done_b), .rx_success(rx_success_b),
        .bus_idle(bus_idle_b), .error_active(error_active_b), .error_passive(error_passive_b),
        .bus_off(bus_off_b), .tec(tec_b), .rec(rec_b), .error_trigger(error_trigger_b),
        .error_frame_active(error_frame_active_b)
    );

    task automatic check(input string name, input logic cond);
        if (cond)
            $display("  [PASS] %s", name);
        else begin
            $display("  [FAIL] %s", name);
            $fatal(1);
        end
    endtask

    always @(posedge clock or negedge reset_n) begin
        if (!reset_n) begin
            saw_a_success    <= 1'b0;
            saw_b_success    <= 1'b0;
            saw_b_lost       <= 1'b0;
            saw_b_rx_success <= 1'b0;
        end
        else begin
            saw_a_success    <= saw_a_success || tx_success_a;
            saw_b_success    <= saw_b_success || tx_success_b;
            saw_b_lost       <= saw_b_lost || tx_arbitration_lost_b;
            saw_b_rx_success <= saw_b_rx_success || rx_success_b;
        end
    end

    initial begin
        reset_n           = 1'b0;
        enable            = 1'b0;
        config_prescaler  = PRESCALER;
        config_prop_seg   = PROP;
        config_phase_seg1 = PS1;
        config_phase_seg2 = PS2;
        rjw               = RJW_VAL;

        tx_request_a      = 1'b0;
        tx_identifier_a   = 11'h100;
        tx_rtr_a          = 1'b0;
        tx_dlc_a          = 4'd1;
        tx_data_a         = 64'hA500_0000_0000_0000;

        tx_request_b      = 1'b0;
        tx_identifier_b   = 11'h180;
        tx_rtr_b          = 1'b0;
        tx_dlc_b          = 4'd1;
        tx_data_b         = 64'h5A00_0000_0000_0000;

        #200;
        reset_n = 1'b1;
        #100;
        enable = 1'b1;

        fork
            wait (bus_idle_a && bus_idle_b);
            begin
                #(BIT_NS * 300);
                $fatal(1, "Bus idle timeout");
            end
        join_any
        disable fork;

        @(posedge clock);
        tx_request_a = 1'b1;
        tx_request_b = 1'b1;

        fork
            wait (tx_active_a && tx_active_b);
            begin
                #(BIT_NS * 30);
                $fatal(1, "Both nodes did not start arbitration");
            end
        join_any
        disable fork;

        @(posedge clock);
        tx_request_a = 1'b0;
        tx_request_b = 1'b0;

        fork
            wait (saw_a_success && saw_b_rx_success);
            begin
                #(BIT_NS * 400);
                $fatal(1, "Arbitration transfer timeout");
            end
        join_any
        disable fork;

        repeat (20) @(posedge clock);

        check("lower numerical identifier wins arbitration", saw_a_success === 1'b1);
        check("higher numerical identifier loses arbitration", saw_b_lost === 1'b1);
        check("losing node does not complete its own TX", saw_b_success === 1'b0);
        check("losing node receives winning frame", saw_b_rx_success === 1'b1);
        check("received identifier is winner ID", rx_identifier_b == tx_identifier_a);
        check("received DLC is winner DLC", rx_dlc_b == tx_dlc_a);
        check("received data is winner data", rx_data_b[63:56] == tx_data_a[63:56]);
        check("winner did not lose arbitration", tx_arbitration_lost_a === 1'b0);
        check("arbitration caused no error counters", tec_a == 9'd0 && tec_b == 9'd0 && rec_a == 9'd0 && rec_b == 9'd0);

        $display(">>> MULTI-NODE ARBITRATION TEST PASSED <<<");
        #1000;
        $finish;
    end

endmodule
