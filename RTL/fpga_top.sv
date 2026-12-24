module fpga_top (
    input  logic        CLK100MHZ,
    input  logic        BTNC,           // Center button = reset (active-high)
    input  logic        BTNU,           // Up button = send frame
    input  logic        BTNL,           // Left button = change ID
    input  logic        BTNR,           // Right button = change data

    input  logic [15:0] SW,             // Switches for configuration

    output logic [15:0] LED,            // Status LEDs
    output logic [6:0]  SEG,            // 7-segment cathodes (active-low)
    output logic        DP,             // Decimal point (active-low)
    output logic [7:0]  AN,             // 7-segment anodes (active-low)

    // CAN Bus Physical Interface (Pmod JA)
    output logic        JA1,            // CAN TX -> Transceiver TXD
    input  logic        JA2             // CAN RX <- Transceiver RXD
);

// ============================================================================
// Clock and Reset
// ============================================================================

logic clock;
logic reset_n;
logic reset_button_n;
logic [1:0] reset_sync;

assign clock   = CLK100MHZ;
assign reset_button_n = ~BTNC;      // BTNC is active-high

// Asynchronous assertion, synchronous release for FPGA fabric safety.
always_ff @(posedge clock or negedge reset_button_n) begin
    if (!reset_button_n)
        reset_sync <= 2'b00;
    else
        reset_sync <= {reset_sync[0], 1'b1};
end

assign reset_n = reset_sync[1];

// ============================================================================
// CAN Physical Pin Mapping
// ============================================================================

logic can_tx_pin;
logic can_rx_pin;

assign JA1       = can_tx_pin;
assign can_rx_pin = JA2;

// ============================================================================
// Button Debounce (~21ms debounce at 100 MHz = 2,097,152 cycles)
// ============================================================================

logic btn_send, btn_id, btn_data;

button_debounce #(.WIDTH(21)) u_debounce_send (
    .clock(clock), .reset_n(reset_n),
    .btn_in(BTNU), .btn_out(btn_send)
);

button_debounce #(.WIDTH(21)) u_debounce_id (
    .clock(clock), .reset_n(reset_n),
    .btn_in(BTNL), .btn_out(btn_id)
);

button_debounce #(.WIDTH(21)) u_debounce_data (
    .clock(clock), .reset_n(reset_n),
    .btn_in(BTNR), .btn_out(btn_data)
);

// ============================================================================
// Frame Configuration
// ============================================================================

// SW[15]    = Loopback mode
// SW[14]    = Listen-only mode
// SW[13]    = RTR bit
// SW[12:9]  = DLC (0-8)
// SW[8:0]   = Lower 9 bits of ID (upper 2 bits cycled by BTNL)

logic        loopback;
logic        listen_only;

assign loopback    = SW[15];
assign listen_only = SW[14];

// CAN Baud Rate Configuration for 500 kbps @ 100 MHz
// Total TQ = 1(SYNC) + 2(PROP) + 3(PS1) + 4(PS2) = 10 TQ
// Prescaler = 100 MHz / (500 kbps * 10) = 20
localparam [5:0] PRESCALER = 6'd20;
localparam [3:0] PROP_SEG  = 4'd2;
localparam [3:0] PS1       = 4'd3;
localparam [3:0] PS2       = 4'd4;
localparam [3:0] RJW       = 4'd2;

// Adjustable frame fields
logic [10:0] tx_identifier;
logic [10:0] raw_tx_identifier;
logic [63:0] tx_data;
logic [3:0]  tx_dlc;
logic [3:0]  raw_tx_dlc;
logic        tx_rtr;

assign raw_tx_dlc = SW[12:9];
assign tx_dlc     = (raw_tx_dlc <= 4'd8) ? raw_tx_dlc : 4'd8;
assign tx_rtr = SW[13];

// ID cycling (BTNL increments upper 2 bits)
logic [1:0] id_upper;
always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n)
        id_upper <= 2'b00;
    else if (btn_id)
        id_upper <= id_upper + 2'd1;
end
assign raw_tx_identifier = {id_upper, SW[8:0]};
assign tx_identifier = (raw_tx_identifier[10:4] == 7'b1111111) ?
                       {7'b1111110, raw_tx_identifier[3:0]} :
                       raw_tx_identifier;

// Data cycling (BTNR cycles through predefined patterns)
logic [2:0] data_pattern;
always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n)
        data_pattern <= 3'd0;
    else if (btn_data)
        data_pattern <= data_pattern + 3'd1;
end

always_comb begin
    case (data_pattern)
        3'd0: tx_data = 64'hDEAD_BEEF_CAFE_BABE;
        3'd1: tx_data = 64'h0123_4567_89AB_CDEF;
        3'd2: tx_data = 64'hFFFF_FFFF_FFFF_FFFF;
        3'd3: tx_data = 64'h0000_0000_0000_0000;
        3'd4: tx_data = 64'h55AA_55AA_55AA_55AA;
        3'd5: tx_data = 64'hAA55_AA55_AA55_AA55;
        3'd6: tx_data = 64'hFF00_FF00_FF00_FF00;
        3'd7: tx_data = 64'h0F0F_0F0F_0F0F_0F0F;
    endcase
end

// ============================================================================
// TX Request Logic (single-shot on button press)
// ============================================================================

logic tx_request;
logic tx_active;
logic tx_done;
logic tx_success;
logic tx_arb_lost;
logic bus_off;

logic tx_pending;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        tx_request <= 1'b0;
        tx_pending <= 1'b0;
    end
    else begin
        if (listen_only || bus_off) begin
            tx_request <= 1'b0;
            tx_pending <= 1'b0;
        end
        else if (btn_send && !tx_active && !tx_pending) begin
            tx_request <= 1'b1;
            tx_pending <= 1'b1;
        end
        else if (tx_active) begin
            tx_request <= 1'b0;
        end
        if (tx_done || tx_arb_lost)
            tx_pending <= 1'b0;
    end
end

// ============================================================================
// CAN Controller Instance
// ============================================================================

logic [10:0] rx_identifier;
logic        rx_rtr;
logic [3:0]  rx_dlc;
logic [63:0] rx_data;
logic [14:0] rx_crc;
logic        rx_active;
logic        rx_done;
logic        rx_success;

logic        bus_idle;
logic        error_active;
logic        error_passive;
logic [8:0]  tec;
logic [8:0]  rec;
logic        error_trigger;
logic        error_frame_active;

can_top u_can (
    .clock              (clock),
    .reset_n            (reset_n),
    .can_tx_pin         (can_tx_pin),
    .can_rx_pin         (can_rx_pin),
    .enable             (1'b1),
    .config_prescaler   (PRESCALER),
    .config_prop_seg    (PROP_SEG),
    .config_phase_seg1  (PS1),
    .config_phase_seg2  (PS2),
    .rjw                (RJW),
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
    .tx_arbitration_lost(tx_arb_lost),
    .rx_request         (1'b1),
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

// ============================================================================
// Success Counters
// ============================================================================

logic [7:0] tx_success_count;
logic [7:0] rx_success_count;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        tx_success_count <= 8'd0;
        rx_success_count <= 8'd0;
    end
    else begin
        if (tx_done && tx_success && tx_success_count < 8'd255)
            tx_success_count <= tx_success_count + 8'd1;
        if (rx_done && rx_success && rx_success_count < 8'd255)
            rx_success_count <= rx_success_count + 8'd1;
    end
end

// ============================================================================
// LED Mapping
// ============================================================================

// LED[0]  = bus_idle
// LED[1]  = tx_active
// LED[2]  = rx_active
// LED[3]  = tx_success (latched for visibility)
// LED[4]  = rx_success (latched for visibility)
// LED[5]  = error_active
// LED[6]  = error_passive
// LED[7]  = bus_off
// LED[8]  = error_frame_active
// LED[9]  = tx_arb_lost
// LED[10] = loopback mode
// LED[11] = listen_only mode
// LED[15:12] = tx_success_count[3:0]

logic tx_success_latch, rx_success_latch;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        tx_success_latch <= 1'b0;
        rx_success_latch <= 1'b0;
    end
    else begin
        if (tx_done && tx_success)
            tx_success_latch <= 1'b1;
        else if (btn_send)
            tx_success_latch <= 1'b0;

        if (rx_done && rx_success)
            rx_success_latch <= 1'b1;
        else if (btn_send)
            rx_success_latch <= 1'b0;
    end
end

assign LED[0]     = bus_idle;
assign LED[1]     = tx_active;
assign LED[2]     = rx_active;
assign LED[3]     = tx_success_latch;
assign LED[4]     = rx_success_latch;
assign LED[5]     = error_active;
assign LED[6]     = error_passive;
assign LED[7]     = bus_off;
assign LED[8]     = error_frame_active;
assign LED[9]     = tx_arb_lost;
assign LED[10]    = loopback;
assign LED[11]    = listen_only;
assign LED[15:12] = tx_success_count[3:0];

// ============================================================================
// 7-Segment Display (shows RX ID, DLC, and error counters)
// ============================================================================
// Digit 7-6: TEC[7:0]
// Digit 5-4: REC[7:0]
// Digit 3-2: RX ID[7:0] (lower 8 bits)
// Digit 1:   RX DLC
// Digit 0:   Data pattern / status

logic [31:0] display_data;
assign display_data = {tec[7:0], rec[7:0], rx_identifier[7:0], rx_dlc, data_pattern, 1'b0};

seven_seg_controller u_seven_seg (
    .clock        (clock),
    .reset_n      (reset_n),
    .display_data (display_data),
    .seg          (SEG),
    .dp           (DP),
    .an           (AN)
);

endmodule


// ============================================================================
// Button Debounce Module
// ============================================================================

module button_debounce #(
    parameter WIDTH = 20
) (
    input  logic clock,
    input  logic reset_n,
    input  logic btn_in,
    output logic btn_out
);

logic [WIDTH-1:0] counter;
logic             btn_sync1, btn_sync2;
logic             btn_state;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        btn_sync1 <= 1'b0;
        btn_sync2 <= 1'b0;
    end
    else begin
        btn_sync1 <= btn_in;
        btn_sync2 <= btn_sync1;
    end
end

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        counter   <= '0;
        btn_state <= 1'b0;
        btn_out   <= 1'b0;
    end
    else begin
        btn_out <= 1'b0;
        if (btn_sync2 != btn_state) begin
            if (counter == {WIDTH{1'b1}})  begin
                btn_state <= btn_sync2;
                if (btn_sync2)
                    btn_out <= 1'b1;
                counter <= '0;
            end
            else begin
                counter <= counter + 1;
            end
        end
        else begin
            counter <= '0;
        end
    end
end

endmodule


// ============================================================================
// 7-Segment Display Controller (8-digit multiplexed)
// ============================================================================

module seven_seg_controller (
    input  logic        clock,
    input  logic        reset_n,
    input  logic [31:0] display_data,
    output logic [6:0]  seg,
    output logic        dp,
    output logic [7:0]  an
);

// Refresh counter (~1 kHz per digit at 100 MHz)
logic [16:0] refresh_counter;
logic [2:0]  digit_select;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n)
        refresh_counter <= '0;
    else
        refresh_counter <= refresh_counter + 1;
end

assign digit_select = refresh_counter[16:14];

// Select which nibble to display
logic [3:0] hex_digit;
always_comb begin
    case (digit_select)
        3'd0: hex_digit = display_data[3:0];
        3'd1: hex_digit = display_data[7:4];
        3'd2: hex_digit = display_data[11:8];
        3'd3: hex_digit = display_data[15:12];
        3'd4: hex_digit = display_data[19:16];
        3'd5: hex_digit = display_data[23:20];
        3'd6: hex_digit = display_data[27:24];
        3'd7: hex_digit = display_data[31:28];
    endcase
end

// Anode control (active-low)
always_comb begin
    an = 8'b11111111;
    an[digit_select] = 1'b0;
end

// Decimal point between TEC/REC and RX fields
assign dp = (digit_select == 3'd4) ? 1'b0 : 1'b1;

// Hex to 7-segment decoder (active-low: 0=ON, 1=OFF)
//   segment order: seg[6:0] = {g, f, e, d, c, b, a}
always_comb begin
    case (hex_digit)
        4'h0: seg = 7'b1000000;
        4'h1: seg = 7'b1111001;
        4'h2: seg = 7'b0100100;
        4'h3: seg = 7'b0110000;
        4'h4: seg = 7'b0011001;
        4'h5: seg = 7'b0010010;
        4'h6: seg = 7'b0000010;
        4'h7: seg = 7'b1111000;
        4'h8: seg = 7'b0000000;
        4'h9: seg = 7'b0010000;
        4'hA: seg = 7'b0001000;
        4'hB: seg = 7'b0000011;
        4'hC: seg = 7'b1000110;
        4'hD: seg = 7'b0100001;
        4'hE: seg = 7'b0000110;
        4'hF: seg = 7'b0001110;
    endcase
end

endmodule
