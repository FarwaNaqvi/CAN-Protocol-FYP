module can_rx (
    input  logic clock,
    input  logic reset_n,
    input  logic rx_request,

    input  logic sample_point,
    input  logic bit_start,

    input  logic can_rx_sync,
    input  logic sof_detected,

    input  logic error_frame_done,

    output logic [10:0] rx_identifier,
    output logic        rx_rtr,
    output logic [3:0]  rx_dlc,
    output logic [63:0] rx_data,
    output logic [14:0] rx_crc,

    output logic        rx_active,
    output logic        rx_done,
    output logic        rx_success,

    output logic        ack_tx,

    output logic        destuffing_active,
    output logic        overload_active,

    output logic        crc_error,
    output logic        form_error,
    output logic        stuff_error,

    output logic [3:0]  current_state
);


// ============================================================================
// State Encoding
// =======a=====================================================================

typedef enum logic [3:0] {
    IDLE          = 4'd0,
    SOF           = 4'd1,
    ID            = 4'd2,
    RTR           = 4'd3,
    CONTROL       = 4'd4,
    DATA          = 4'd5,
    CRC           = 4'd6,
    CRC_DELIMITER = 4'd7,
    ACK           = 4'd8,
    EOF           = 4'd9,
    IFS           = 4'd10,
    ERROR         = 4'd11,
    COMPLETE      = 4'd12
} state_t;
state_t state;


// ============================================================================
// Internal Registers
// ============================================================================

// Status registers
logic        frame_received;
logic        config_valid;

// Identifier Field (11 bits)
logic [10:0] id_shift_reg;
logic [3:0]  id_counter;

// RTR
logic        rtr_bit;
logic        rtr_sampled;
logic        skip_data;

// Control Field (r0, r1, dlc)
logic [5:0]  control_shift_reg;
logic [2:0]  control_counter;

// Data Field (0-8 bytes)
logic [63:0] data_shift_reg;
logic [6:0]  data_counter;
logic [6:0]  total_data_bits;  // Calculated from dlc

// CRC field (15 bits)
logic [14:0] crc_shift_reg;
logic [3:0]  crc_counter;

// Crc Calculation
logic [14:0] crc_calc;
logic        crc_calc_active;
assign       crc_calc_active = (state == SOF || state == ID || state == RTR || 
                               state == CONTROL || state == DATA);
logic        crc_match;
assign       crc_match = (crc_shift_reg == crc_calc);

// Crc Delimiter
logic        crc_delimiter;

// ACK Field
logic        ack_bit;
logic [1:0]  ack_counter;


// EOF Field (7 recessive bits)
logic [2:0]  eof_counter;

// IFS (3 recessive bits)
logic [1:0]  ifs_counter;

// ERROR REGISTERS
logic        crc_error_r;
logic        form_error_r;
logic        stuff_error_r;
logic        crc_mismatch_latched;

// FORM ERROR FLAGS (CRC DELIMITER, ACK, EOF)
logic        crc_form_error;
logic        ack_form_error;
logic        eof_form_error;

// Bit destuffing interface
logic        destuffed_bit_valid;
logic        destuffed_bit_value;
logic        stuff_error_flag;
logic        destuffing_pending;

// Error Detection Logic
logic        error_detected;
assign       error_detected = stuff_error_flag && destuffing_active;

// Overload Condition
logic        overload_trigger;
logic        overload_condition;
assign       overload_condition = (state == IFS && sample_point && can_rx_sync == 1'b0);


// ============================================================================
// CRC Calculator Sub-Module
// ============================================================================
logic  crc_enable;
assign crc_enable = (crc_calc_active && destuffed_bit_valid);

crc_calc u_crc_calc (
    .clock      (clock),
    .reset_n    (reset_n),
    .init       (state == IDLE),
    .enable     (crc_enable),
    .tx_bit_raw (destuffed_bit_value),
    .crc_calc   (crc_calc)
);

// ============================================================================
// FSM + Data Path
// ============================================================================
always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        state              <= IDLE;
        config_valid       <= 1'b0;
        frame_received     <= 1'b0;
        id_shift_reg       <= 11'h0;
        id_counter         <= 4'd0;
        rtr_bit            <= 1'b0;
        rtr_sampled        <= 1'b0;
        skip_data          <= 1'b0;
        control_shift_reg  <= 6'h0;
        control_counter    <= 3'd0;
        data_shift_reg     <= 64'h0;
        data_counter       <= 7'd0;
        total_data_bits    <= 7'd0;
        crc_shift_reg      <= 15'h0;
        crc_counter        <= 4'd0;
        crc_delimiter      <= 1'b0;
        ack_bit            <= 1'b1;
        ack_counter        <= 2'd0;
        eof_counter        <= 3'd0;
        ifs_counter        <= 2'd0;
        crc_error_r        <= 1'b0;
        stuff_error_r      <= 1'b0;
        form_error_r       <= 1'b0;
        crc_mismatch_latched <= 1'b0;
        eof_form_error     <= 1'b0;
        crc_form_error     <= 1'b0;
        ack_form_error     <= 1'b0;
        overload_trigger   <= 1'b0;
    end
    else begin
        case (state)

            IDLE: begin
                config_valid      <= 1'b0;
                frame_received    <= 1'b0;
                skip_data         <= 1'b0;
                ack_bit           <= 1'b1;
                crc_error_r       <= 1'b0;
                stuff_error_r     <= 1'b0;
                form_error_r      <= 1'b0;
                crc_mismatch_latched <= 1'b0;
                overload_trigger  <= 1'b0;
                if (sof_detected) begin
                    state      <= SOF;
                    id_counter <= 4'd0;
                end
            end
            SOF: begin
                if (error_detected && bit_start) begin
                    state         <= ERROR;
                    stuff_error_r <= 1'b1;
                end
                else if (bit_start) begin
                    state      <= ID;
                    id_counter <= 4'd0;
                end
            end
            ID: begin
                if (error_detected && bit_start) begin
                    state         <= ERROR;
                    stuff_error_r <= 1'b1;
                end
                else begin
                    if (destuffed_bit_valid && id_counter < 4'd11) begin
                        id_shift_reg <= {id_shift_reg[9:0], destuffed_bit_value};
                        id_counter   <= id_counter + 4'd1;
                    end
                    if (id_counter == 4'd11 && bit_start) begin
                        state       <= RTR;
                        rtr_sampled <= 1'b0;
                    end
                end
            end
            RTR: begin
                if (error_detected && bit_start) begin
                    state         <= ERROR;
                    stuff_error_r <= 1'b1;
                end
                else begin
                    if (destuffed_bit_valid && !rtr_sampled) begin
                        rtr_bit     <= destuffed_bit_value;
                        rtr_sampled <= 1'b1;
                    end
                    if (rtr_sampled && bit_start) begin
                        state           <= CONTROL;
                        skip_data       <= rtr_bit;
                        control_counter <= 3'd0;
                    end
                end
            end
            CONTROL: begin
                if (error_detected && bit_start) begin
                    state         <= ERROR;
                    stuff_error_r <= 1'b1;
                end
                else begin
                    if (destuffed_bit_valid && control_counter < 3'd6) begin
                        control_shift_reg <= {control_shift_reg[4:0], destuffed_bit_value};
                        control_counter   <= control_counter + 3'd1;
                    end
                    if (control_counter == 3'd6 && bit_start) begin
                        if (skip_data || control_shift_reg[3:0] == 4'd0) begin
                            state       <= CRC;
                            crc_counter <= 4'd0;
                        end
                        else begin
                            state           <= DATA;
                            data_counter    <= 7'd0;
                            total_data_bits <= (control_shift_reg[3:0] <= 4'd8) ? (control_shift_reg[3:0] * 7'd8) : 7'd64;
                        end
                    end
                end
            end
            DATA: begin
                if (error_detected && bit_start) begin
                    state         <= ERROR;
                    stuff_error_r <= 1'b1;
                end
                else begin
                    if (destuffed_bit_valid && data_counter < total_data_bits) begin
                        data_shift_reg <= {data_shift_reg[62:0], destuffed_bit_value};
                        data_counter   <= data_counter + 7'd1;
                    end
                    if (data_counter == total_data_bits && bit_start) begin
                        state       <= CRC;
                        crc_counter <= 4'd0;
                    end
                end
            end
            CRC: begin
                if (error_detected && bit_start) begin
                    state         <= ERROR;
                    stuff_error_r <= 1'b1;
                end
                else begin
                    if (destuffed_bit_valid && crc_counter < 4'd15) begin
                        crc_shift_reg <= {crc_shift_reg[13:0], destuffed_bit_value};
                        crc_counter   <= crc_counter + 4'd1;
                    end
                    if (crc_counter == 4'd15 && bit_start && !destuffing_pending) begin
                        state          <= CRC_DELIMITER;
                        crc_delimiter  <= 1'b0;
                        crc_form_error <= 1'b0;
                        crc_mismatch_latched <= !crc_match;
                    end
                end
            end
            CRC_DELIMITER: begin
                if (sample_point && !crc_delimiter) begin
                    crc_delimiter <= 1'b1;
                    if (can_rx_sync == 1'b0) begin
                        crc_form_error <= 1'b1;
                    end
                end
                if ((error_detected || crc_form_error) && bit_start) begin
                    state <= ERROR;
                    if (crc_form_error) begin
                        form_error_r <= 1'b1;
                    end
                end
                else if (crc_delimiter && bit_start) begin
                    state          <= ACK;
                    ack_counter    <= 2'd0;
                    ack_form_error <= 1'b0;
                    ack_bit        <= crc_mismatch_latched ? 1'b1 : 1'b0;
                end
            end
            ACK: begin
                if (sample_point && ack_counter == 2'd1) begin
                    if (can_rx_sync == 1'b0) begin
                        ack_form_error <= 1'b1;
                    end
                end
                if ((error_detected || ack_form_error) && bit_start) begin
                    state        <= ERROR;
                    form_error_r <= 1'b1;
                end
                else if (bit_start) begin
                    if (ack_counter == 2'd0) begin
                        ack_counter <= 2'd1;
                        ack_bit     <= 1'b1;
                    end
                    else if (ack_counter == 2'd1) begin
                        if (crc_mismatch_latched) begin
                            state       <= ERROR;
                            crc_error_r <= 1'b1;
                        end
                        else begin
                            state          <= EOF;
                            eof_counter    <= 3'd1;
                            eof_form_error <= 1'b0;
                        end
                    end
                end
            end
            EOF: begin
                if (sample_point) begin
                    if (can_rx_sync == 1'b0) begin
                        eof_form_error <= 1'b1;
                    end
                end
                if ((error_detected || eof_form_error) && bit_start) begin
                    state        <= ERROR;
                    form_error_r <= 1'b1;
                end
                else if (eof_counter == 3'd6 && bit_start) begin
                    // Bosch CAN 2.0A: a received message is valid if no error
                    // occurred up to the last-but-one EOF bit. Intermission
                    // overload signalling must not erase this completed frame.
                    config_valid   <= !crc_error_r && !stuff_error_r && !form_error_r;
                    frame_received <= !crc_error_r && !stuff_error_r && !form_error_r;
                    eof_counter    <= eof_counter + 3'd1;
                end
                else if (eof_counter == 3'd7 && bit_start) begin
                    state       <= IFS;
                    ifs_counter <= 2'd1;
                end
                else if (bit_start) begin
                    eof_counter <= eof_counter + 3'd1;
                end
            end
            IFS: begin
                if (overload_condition) begin
                    overload_trigger <= 1'b1;
                end
                if (overload_trigger && bit_start) begin
                    state <= ERROR;
                end
                else if (ifs_counter == 2'd3 && bit_start) begin
                    state <= COMPLETE;
                end
                else if (bit_start) begin
                    ifs_counter <= ifs_counter + 2'd1;
                end
            end
            COMPLETE: begin
                config_valid   <= !crc_error_r && !stuff_error_r && !form_error_r;
                frame_received <= 1'b1;
                state          <= IDLE;
            end
            ERROR: begin
                config_valid     <= 1'b0;
                frame_received   <= 1'b0;
                ack_bit          <= 1'b1;
                overload_trigger <= 1'b0;
                if (error_frame_done) begin
                    state       <= IFS;
                    ifs_counter <= 2'd1;
                end
            end
            default: begin
                state <= IDLE;
            end
        endcase
    end
end



// ============================================================================
// Output Assignments
// ============================================================================

assign rx_identifier   = id_shift_reg;
assign rx_rtr          = rtr_bit;
assign rx_dlc          = control_shift_reg[3:0];
assign rx_data         = (total_data_bits == 7'd0) ? 64'h0 : (data_shift_reg << (7'd64 - total_data_bits));
assign rx_crc          = crc_shift_reg;

assign rx_active       = (state != IDLE && state != ERROR && state != COMPLETE);
assign rx_done         = frame_received;
assign rx_success      = frame_received && config_valid;

assign ack_tx          = ack_bit;

assign crc_error       = crc_error_r;
assign form_error      = form_error_r;
assign stuff_error     = stuff_error_r;

assign current_state   = state;
assign overload_active = overload_trigger;

assign destuffing_active = (state == ID || state == RTR ||
                            state == CONTROL || state == DATA || state == CRC);


// ============================================================================
// Bit Destuffing Sub-Module (kept separate)
// ============================================================================
logic  destuffing_enable;
assign destuffing_enable = (rx_request && state != ERROR);

bit_destuffing u_bit_destuffing (
    .clock               (clock),
    .reset_n             (reset_n),
    .enable              (destuffing_enable),
    .can_rx_sync         (can_rx_sync),
    .sample_point        (sample_point),
    .destuffing_active   (destuffing_active),
    .destuffed_bit_valid (destuffed_bit_valid),
    .destuffed_bit_value (destuffed_bit_value),
    .stuff_error         (stuff_error_flag),
    .destuffing_pending  (destuffing_pending)
);

endmodule
