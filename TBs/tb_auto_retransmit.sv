`timescale 1ns/1ps

module tb_auto_retransmit;

    localparam CLK_PERIOD    = 20;
    localparam PRESCALER     = 6'd2;
    localparam PROP          = 4'd2;
    localparam PS1           = 4'd4;
    localparam PS2           = 4'd4;
    localparam RJW_VAL       = 4'd2;
    localparam TOTAL_TQ      = 1 + PROP + PS1 + PS2;
    localparam BIT_CLOCKS    = PRESCALER * TOTAL_TQ;
    localparam BIT_NS        = BIT_CLOCKS * CLK_PERIOD;
    localparam FRAME_TIMEOUT = BIT_NS * 500;

    logic        clock, reset_n;
    logic        can_tx_pin, can_rx_pin;
    logic        enable;
    logic [5:0]  config_prescaler;
    logic [3:0]  config_prop_seg, config_phase_seg1, config_phase_seg2, rjw;
    logic        loopback, listen_only;
    logic        tx_request;
    logic [10:0] tx_identifier;
    logic        tx_rtr;
    logic [3:0]  tx_dlc;
    logic [63:0] tx_data;
    logic        tx_active, tx_done, tx_success, tx_arbitration_lost;
    logic        rx_request;
    logic [10:0] rx_identifier;
    logic        rx_rtr;
    logic [3:0]  rx_dlc;
    logic [63:0] rx_data;
    logic [14:0] rx_crc;
    logic        rx_active, rx_done, rx_success;
    logic        bus_idle, error_active, error_passive, bus_off;
    logic [8:0]  tec, rec;
    logic        error_trigger, error_frame_active;
    logic        allow_external_ack;
    logic        saw_error_trigger;
    logic        saw_tx_success;

    initial clock = 1'b0;
    always #(CLK_PERIOD/2) clock = ~clock;

    always_comb begin
        can_rx_pin = can_tx_pin;
        if (allow_external_ack && dut.tx_state == 4'd8 && dut.u_tx.ack_counter == 2'd0)
            can_rx_pin = 1'b0;
    end

    can_top dut (
        .clock(clock),
        .reset_n(reset_n),
        .can_tx_pin(can_tx_pin),
        .can_rx_pin(can_rx_pin),
        .enable(enable),
        .config_prescaler(config_prescaler),
        .config_prop_seg(config_prop_seg),
        .config_phase_seg1(config_phase_seg1),
        .config_phase_seg2(config_phase_seg2),
        .rjw(rjw),
        .loopback(loopback),
        .listen_only(listen_only),
        .tx_request(tx_request),
        .tx_identifier(tx_identifier),
        .tx_rtr(tx_rtr),
        .tx_dlc(tx_dlc),
        .tx_data(tx_data),
        .tx_active(tx_active),
        .tx_done(tx_done),
        .tx_success(tx_success),
        .tx_arbitration_lost(tx_arbitration_lost),
        .rx_request(rx_request),
        .rx_identifier(rx_identifier),
        .rx_rtr(rx_rtr),
        .rx_dlc(rx_dlc),
        .rx_data(rx_data),
        .rx_crc(rx_crc),
        .rx_active(rx_active),
        .rx_done(rx_done),
        .rx_success(rx_success),
        .bus_idle(bus_idle),
        .error_active(error_active),
        .error_passive(error_passive),
        .bus_off(bus_off),
        .tec(tec),
        .rec(rec),
        .error_trigger(error_trigger),
        .error_frame_active(error_frame_active)
    );

    task automatic check(string name, logic cond);
        if (cond)
            $display("  [PASS] %s", name);
        else begin
            $display("  [FAIL] %s", name);
            $fatal(1);
        end
    endtask

    always @(posedge clock) begin
        if (!reset_n) begin
            saw_error_trigger <= 1'b0;
            saw_tx_success    <= 1'b0;
        end
        else begin
            saw_error_trigger <= saw_error_trigger || error_trigger;
            saw_tx_success    <= saw_tx_success || tx_success;
            if (error_trigger)
                allow_external_ack <= 1'b1;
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
        loopback          = 1'b0;
        listen_only       = 1'b0;
        tx_request        = 1'b0;
        tx_identifier     = 11'h123;
        tx_rtr            = 1'b0;
        tx_dlc            = 4'd1;
        tx_data           = 64'hA500_0000_0000_0000;
        rx_request        = 1'b1;
        allow_external_ack = 1'b0;

        #200;
        reset_n = 1'b1;
        #100;
        enable = 1'b1;

        fork
            @(posedge bus_idle);
            begin
                #(FRAME_TIMEOUT);
                $fatal(1, "Bus idle timeout");
            end
        join_any
        disable fork;

        @(posedge clock);
        tx_request = 1'b1;
        @(posedge tx_active);
        tx_request = 1'b0;

        fork
            @(posedge tx_done);
            begin
                #(FRAME_TIMEOUT);
                $fatal(1, "Retransmission timeout");
            end
        join_any
        disable fork;

        check("first attempt produced an error", saw_error_trigger === 1'b1);
        check("retry succeeded after external ACK", (saw_tx_success || tx_success) === 1'b1);
        check("TEC incremented for failed first attempt", tec >= 9'd8);
        check("node did not go bus-off", bus_off === 1'b0);

        $display(">>> AUTO RETRANSMIT TEST PASSED <<<");
        #1000;
        $finish;
    end

endmodule
