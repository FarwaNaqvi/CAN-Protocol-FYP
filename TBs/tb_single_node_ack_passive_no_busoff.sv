`timescale 1ns/1ps

module tb_single_node_ack_passive_no_busoff;

    localparam CLK_PERIOD = 20;
    localparam PRESCALER  = 6'd2;
    localparam PROP       = 4'd2;
    localparam PS1        = 4'd4;
    localparam PS2        = 4'd4;
    localparam RJW_VAL    = 4'd2;
    localparam TOTAL_TQ   = 1 + PROP + PS1 + PS2;
    localparam BIT_CLOCKS = PRESCALER * TOTAL_TQ;
    localparam BIT_NS     = BIT_CLOCKS * CLK_PERIOD;

    logic        clock, reset_n;
    logic        can_tx_pin;
    wire         can_rx_pin;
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

    integer error_count;
    logic [8:0] passive_entry_tec;

    assign can_rx_pin = can_tx_pin;

    initial clock = 1'b0;
    always #(CLK_PERIOD/2) clock = ~clock;

    can_top dut (
        .clock              (clock),
        .reset_n            (reset_n),
        .can_tx_pin         (can_tx_pin),
        .can_rx_pin         (can_rx_pin),
        .enable             (enable),
        .config_prescaler   (config_prescaler),
        .config_prop_seg    (config_prop_seg),
        .config_phase_seg1  (config_phase_seg1),
        .config_phase_seg2  (config_phase_seg2),
        .rjw                (rjw),
        .loopback           (loopback),
        .listen_only        (listen_only),
        .tx_request         (tx_request),
        .tx_identifier      (tx_identifier),
        .tx_rtr             (tx_rtr),
        .tx_dlc             (tx_dlc),
        .tx_data            (tx_data),
        .tx_active          (tx_active),
        .tx_done            (tx_done),
        .tx_success         (tx_success),
        .tx_arbitration_lost(tx_arbitration_lost),
        .rx_request         (rx_request),
        .rx_identifier      (rx_identifier),
        .rx_rtr             (rx_rtr),
        .rx_dlc             (rx_dlc),
        .rx_data            (rx_data),
        .rx_crc             (rx_crc),
        .rx_active          (rx_active),
        .rx_done            (rx_done),
        .rx_success         (rx_success),
        .bus_idle           (bus_idle),
        .error_active       (error_active),
        .error_passive      (error_passive),
        .bus_off            (bus_off),
        .tec                (tec),
        .rec                (rec),
        .error_trigger      (error_trigger),
        .error_frame_active (error_frame_active)
    );

    task automatic check(string name, logic cond);
        if (cond)
            $display("  [PASS] %s", name);
        else begin
            $display("  [FAIL] %s", name);
            $fatal(1);
        end
    endtask

    always @(posedge clock or negedge reset_n) begin
        if (!reset_n) begin
            error_count       <= 0;
            passive_entry_tec <= 9'd0;
        end
        else begin
            if (error_trigger) begin
                error_count <= error_count + 1;
            end
            if (error_passive && passive_entry_tec == 9'd0) begin
                passive_entry_tec <= tec;
            end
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
        tx_data           = 64'hAB00_0000_0000_0000;
        rx_request        = 1'b1;

        #200;
        reset_n = 1'b1;
        #100;
        enable = 1'b1;

        fork
            @(posedge bus_idle);
            begin
                #(BIT_NS * 200);
                $fatal(1, "Bus idle timeout");
            end
        join_any
        disable fork;

        @(posedge clock);
        tx_request = 1'b1;
        @(posedge tx_active);
        tx_request = 1'b0;

        fork
            begin
                wait (error_count >= 24);
            end
            begin
                #(BIT_NS * 5000);
                $fatal(1, "Repeated ACK-error timeout");
            end
        join_any
        disable fork;

        repeat (20) @(posedge clock);

        check("node reached error-passive", error_passive === 1'b1);
        check("passive entry occurred at TEC 128", passive_entry_tec == 9'd128);
        check("passive ACK-only retries do not increase TEC", tec == 9'd128);
        check("single unacknowledged node does not go bus-off", bus_off === 1'b0);
        check("TX does not falsely complete", tx_done === 1'b0 && tx_success === 1'b0);

        $display(">>> SINGLE-NODE PASSIVE ACK EXCEPTION TEST PASSED <<<");
        #1000;
        $finish;
    end

endmodule
