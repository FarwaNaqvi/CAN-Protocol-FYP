module can_tx (
    input  logic        clock,
    input  logic        reset_n,
    input  logic        tx_request,

    input  logic        can_rx_sync,
    input  logic        bus_idle,

    input  logic        sample_point,
    input  logic        bit_start,

    input  logic [10:0] identifier,
    input  logic        rtr,
    input  logic [3:0]  dlc,
    input  logic [63:0] data,

    input  logic        bit_error,

    input  logic        arbitration_lost,

    input  logic        error_passive,
    input  logic        error_frame_active,
    input  logic        error_frame_done,

    output logic        tx_bit,
    output logic        tx_active,
    output logic        tx_done,
    output logic        tx_success,

    output logic        stuffing_active,

    output logic        ack_error,
    output logic        form_error,

    output logic        arbitration_stuff_error,
    output logic        stuff_bit,
    output logic [3:0]  current_state
);

// ============================================================================
// State Encoding
// ============================================================================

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
    COMPLETE      = 4'd12,
    SUSPEND       = 4'd13,
    RETRY_WAIT    = 4'd14
} state_t;
state_t state;


// ============================================================================
// Internal Registers
// ============================================================================

logic skip_data;
logic tx_bit_raw;

logic frame_corrupted;
logic [10:0] identifier_latched;
logic        rtr_latched;
logic [3:0]  dlc_latched;
logic [63:0] data_latched;

// Identifier Field (11 bits)
logic [9:0] id_shift_reg;
logic [3:0] id_counter;

// Control Field (r0, r1, dlc)
logic [4:0] control_shift_reg;
logic [2:0] control_counter;

// Data Field (0-8 bytes)
logic [62:0] data_shift_reg;
logic [6:0]  data_counter;
logic [6:0]  total_data_bits;  // Calculated from dlc

// CRC field (15 bits)
logic [13:0] crc_shift_reg;
logic [3:0]  crc_counter;

// Crc Calculation
logic [14:0] crc_calc;
logic        crc_calc_active;
assign       crc_calc_active = (state == SOF || state == ID || state == RTR || 
                               state == CONTROL || state == DATA);

// Crc Delimiter
logic crc_delimiter;

// ACK Field
logic       ack_received;
logic [1:0] ack_counter;

// EOF Field (7 recessive bits)
logic [2:0] eof_counter;

// IFS (3 recessive bits)
logic [1:0] ifs_counter;

// Suspend Transmission (8 recessive bits for error-passive transmitters)
logic [3:0] suspend_counter;

// ERROR REGISTERS
logic ack_error_r;
logic form_error_r;

// FORM ERROR FLAGS (CRC DELIMITER, ACK, EOF)
logic crc_form_error;
logic ack_form_error;
logic eof_form_error;

// Bit Stuffing
logic       stuff_bit_inserted;
logic       stuff_bit_value;
logic [2:0] stuff_counter;

// Error Detection Logic
logic  error_detected;
assign error_detected = bit_error && (state != IDLE) && (state != COMPLETE) &&
                        (state != ERROR) && (state != IFS) &&
                        (state != SUSPEND) && (state != RETRY_WAIT);

// Bosch CAN 2.0A transmit-side frame legality checks
logic valid_identifier;
logic valid_dlc;
logic tx_frame_valid;
assign valid_identifier = (identifier[10:4] != 7'b1111111);
assign valid_dlc        = (dlc <= 4'd8);
assign tx_frame_valid   = valid_identifier && valid_dlc;


// ============================================================================
// CRC Calculator Sub-Module
// ============================================================================
logic        crc_enable;
assign       crc_enable = (crc_calc_active && sample_point && !stuff_bit_inserted);

crc_calc u_crc_calc (
    .clock      (clock),
    .reset_n    (reset_n),
    .init       (state == IDLE || state == RETRY_WAIT),
    .enable     (crc_enable),
    .tx_bit_raw (tx_bit_raw),
    .crc_calc   (crc_calc)
);

// ============================================================================
// FSM + Data Path
// ============================================================================
always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        state             <= IDLE;
        tx_bit_raw        <= 1'b1;
        skip_data         <= 1'b0;
        frame_corrupted   <= 1'b0;
        identifier_latched <= 11'd0;
        rtr_latched       <= 1'b0;
        dlc_latched       <= 4'd0;
        data_latched      <= 64'd0;
        id_shift_reg      <= 10'd0;
        id_counter        <= 4'd0;
        control_shift_reg <= 5'd0;
        control_counter   <= 3'd0;
        data_shift_reg    <= 63'd0;
        data_counter      <= 7'd0;
        total_data_bits   <= 7'd0;
        crc_shift_reg     <= 14'd0;
        crc_counter       <= 4'd0;
        crc_delimiter     <= 1'b0;
        ack_received      <= 1'b0;
        ack_counter       <= 2'd0;
        eof_counter       <= 3'd0;
        ifs_counter       <= 2'd0;
        suspend_counter   <= 4'd0;
        ack_error_r       <= 1'b0;
        form_error_r      <= 1'b0;
        crc_form_error    <= 1'b0;
        ack_form_error    <= 1'b0;
        eof_form_error    <= 1'b0;
    end
    
    else begin

        ack_error_r  <= 1'b0;
        form_error_r <= 1'b0;

        case (state)

            IDLE: begin
                tx_bit_raw      <= 1'b1;
                frame_corrupted <= 1'b0;
                if (tx_request && bus_idle && bit_start) begin
                    if (!tx_frame_valid) begin
                        state           <= COMPLETE;
                        tx_bit_raw      <= 1'b1;
                        frame_corrupted <= 1'b1;
                    end
                    else begin
                        identifier_latched <= identifier;
                        rtr_latched        <= rtr;
                        dlc_latched        <= dlc;
                        data_latched       <= data;
                        state           <= SOF;
                        tx_bit_raw      <= 1'b0;
                        skip_data       <= rtr;
                        id_counter      <= 4'd0;
                        control_counter <= 3'd0;
                        data_counter    <= 7'd0;
                        crc_counter     <= 4'd0;
                        crc_delimiter   <= 1'b0;
                        ack_counter     <= 2'd0;
                        ack_received    <= 1'b0;
                        eof_counter     <= 3'd0;
                        ifs_counter     <= 2'd0;
                        suspend_counter <= 4'd0;
                        crc_form_error  <= 1'b0;
                        ack_form_error  <= 1'b0;
                        eof_form_error  <= 1'b0;
                    end
                end
            end
            SOF: begin
                if (error_detected && bit_start) begin
                    state <= ERROR;
                end
                else if (!stuff_bit_inserted && bit_start) begin
                    state        <= ID;
                    tx_bit_raw   <= identifier_latched[10];
                    id_shift_reg <= identifier_latched[9:0];
                    id_counter   <= 4'd1;
                end
            end
            ID: begin
                if (error_detected && bit_start) begin
                    state <= ERROR;
                end
                else if (arbitration_lost && bit_start) begin
                    state <= IDLE;
                end
                else if (!stuff_bit_inserted && bit_start) begin
                    if (id_counter == 4'd11) begin
                        state      <= RTR;
                        tx_bit_raw <= rtr_latched;
                    end
                    else begin
                        tx_bit_raw   <= id_shift_reg[9];
                        id_shift_reg <= {id_shift_reg[8:0], 1'b1};
                        id_counter   <= id_counter + 4'd1;
                    end
                end
            end
            RTR: begin
                if (error_detected && bit_start) begin
                    state <= ERROR;
                end
                else if (arbitration_lost && bit_start) begin
                    state <= IDLE;
                end
                else if (!stuff_bit_inserted && bit_start) begin
                    state             <= CONTROL;
                    tx_bit_raw        <= 1'b0;
                    control_shift_reg <= {1'b0, dlc_latched};
                    control_counter   <= 3'd1;
                end
            end
            CONTROL: begin
                if (error_detected && bit_start) begin
                    state <= ERROR;
                end
                else if (!stuff_bit_inserted && bit_start) begin
                    if (control_counter == 3'd6) begin
                        if (skip_data) begin
                            state          <= CRC;
                            tx_bit_raw     <= crc_calc[14];
                            crc_shift_reg  <= crc_calc[13:0];
                            crc_counter    <= 4'd1;
                        end
                        else if (dlc_latched == 4'd0) begin
                            state          <= CRC;
                            tx_bit_raw     <= crc_calc[14];
                            crc_shift_reg  <= crc_calc[13:0];
                            crc_counter    <= 4'd1;
                        end
                        else begin
                            state           <= DATA;
                            total_data_bits <= (dlc_latched <= 4'd8) ? (dlc_latched * 7'd8) : 7'd64;
                            tx_bit_raw      <= data_latched[63];
                            data_shift_reg  <= data_latched[62:0];
                            data_counter    <= 7'd1;
                        end
                    end
                    else begin
                        tx_bit_raw        <= control_shift_reg[4];
                        control_shift_reg <= {control_shift_reg[3:0], 1'b1};
                        control_counter   <= control_counter + 3'd1;
                    end
                end
            end
            DATA: begin
                if (error_detected && bit_start) begin
                    state <= ERROR;
                end
                else if (!stuff_bit_inserted && bit_start) begin
                    if (data_counter == total_data_bits) begin
                        state          <= CRC;
                        tx_bit_raw     <= crc_calc[14];
                        crc_shift_reg  <= crc_calc[13:0];
                        crc_counter    <= 4'd1;
                    end
                    else begin
                        tx_bit_raw     <= data_shift_reg[62];
                        data_shift_reg <= {data_shift_reg[61:0], 1'b1};
                        data_counter   <= data_counter + 7'd1;
                    end
                end
            end
            CRC: begin
                if (error_detected && bit_start) begin
                    state <= ERROR;
                end
                else if (!stuff_bit_inserted && bit_start) begin
                    if (crc_counter == 4'd15) begin
                        state          <= CRC_DELIMITER;
                        tx_bit_raw     <= 1'b1;
                        crc_delimiter  <= 1'b0;
                        crc_form_error <= 1'b0;
                    end
                    else begin
                        tx_bit_raw    <= crc_shift_reg[13];
                        crc_shift_reg <= {crc_shift_reg[12:0], 1'b1};
                        crc_counter   <= crc_counter + 4'd1;
                    end
                end
            end
            CRC_DELIMITER: begin
                if (!stuff_bit_inserted) begin
                    if (sample_point && !crc_delimiter) begin
                        crc_delimiter <= 1'b1;
                        if (can_rx_sync == 1'b0) begin
                            crc_form_error <= 1'b1;
                        end
                    end
                    if ((error_detected || crc_form_error)  && bit_start) begin
                        state        <= ERROR;
                        if (crc_form_error) begin
                            form_error_r <= 1'b1;
                        end
                    end
                    else if (crc_delimiter && bit_start) begin
                        state          <= ACK;
                        tx_bit_raw     <= 1'b1;
                        ack_counter    <= 2'd0;
                        ack_received   <= 1'b0;
                        ack_form_error <= 1'b0;
                    end
                end
            end
            ACK: begin
                if (sample_point && ack_counter == 2'd0) begin
                    ack_received <= (can_rx_sync == 1'b0);
                end
                if (sample_point && ack_counter == 2'd1) begin
                    if (can_rx_sync == 1'b0) begin
                        ack_form_error <= 1'b1;
                    end
                end
                if (bit_start) begin
                    if (ack_counter == 2'd0) begin
                        ack_counter <= 2'd1;
                        tx_bit_raw  <= 1'b1;
                    end
                    else if (ack_counter == 2'd1) begin
                        if (ack_form_error) begin
                            state        <= ERROR;
                            form_error_r <= 1'b1;
                        end
                        else if (!ack_received) begin
                            state       <= ERROR;
                            ack_error_r <= 1'b1;
                        end
                        else begin
                            state          <= EOF;
                            tx_bit_raw     <= 1'b1;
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
                    form_error_r <= eof_form_error;
                end
                else if (eof_counter == 3'd7 && bit_start) begin
                    state       <= IFS;
                    tx_bit_raw  <= 1'b1;
                    ifs_counter <= 2'd1;
                end
                else if (bit_start) begin
                    eof_counter <= eof_counter + 3'd1;
                    tx_bit_raw  <= 1'b1;
                end
            end
            IFS: begin
                if (ifs_counter == 2'd3 && bit_start) begin
                    if (error_passive) begin
                        state           <= SUSPEND;
                        suspend_counter <= 4'd1;
                        tx_bit_raw      <= 1'b1;
                    end
                    else if (frame_corrupted) begin
                        state      <= RETRY_WAIT;
                        tx_bit_raw <= 1'b1;
                    end
                    else begin
                        state <= COMPLETE;
                    end
                end
                else if (bit_start) begin
                    ifs_counter <= ifs_counter + 2'd1;
                end
            end
            SUSPEND: begin
                tx_bit_raw <= 1'b1;
                if (sample_point && can_rx_sync == 1'b0) begin
                    state <= frame_corrupted ? RETRY_WAIT : COMPLETE;
                end
                else if (suspend_counter == 4'd8 && bit_start) begin
                    state <= frame_corrupted ? RETRY_WAIT : COMPLETE;
                end
                else if (bit_start) begin
                    suspend_counter <= suspend_counter + 4'd1;
                end
            end
            RETRY_WAIT: begin
                tx_bit_raw <= 1'b1;
                if (bus_idle && bit_start) begin
                    state           <= SOF;
                    tx_bit_raw      <= 1'b0;
                    skip_data       <= rtr_latched;
                    frame_corrupted <= 1'b0;
                    id_counter      <= 4'd0;
                    control_counter <= 3'd0;
                    data_counter    <= 7'd0;
                    total_data_bits <= 7'd0;
                    crc_counter     <= 4'd0;
                    crc_delimiter   <= 1'b0;
                    ack_counter     <= 2'd0;
                    ack_received    <= 1'b0;
                    eof_counter     <= 3'd0;
                    ifs_counter     <= 2'd0;
                    suspend_counter <= 4'd0;
                    crc_form_error  <= 1'b0;
                    ack_form_error  <= 1'b0;
                    eof_form_error  <= 1'b0;
                end
            end
            ERROR: begin
                tx_bit_raw      <= 1'b1;
                frame_corrupted <= 1'b1;
                if (error_frame_done) begin
                    state       <= IFS;
                    ifs_counter <= 2'd1;
                    suspend_counter <= 4'd0;
                    tx_bit_raw  <= 1'b1;
                end
            end
            COMPLETE: begin
                state      <= IDLE;
                tx_bit_raw <= 1'b1;
            end
            default: begin
                state      <= IDLE;
                tx_bit_raw <= 1'b1;
            end
        endcase
    end
end



// ============================================================================
// Output Assignments
// ============================================================================

assign tx_bit                  = stuff_bit_inserted ? stuff_bit_value : tx_bit_raw;
assign tx_active               = (state != IDLE) && (state != COMPLETE);
assign tx_done                 = (state == COMPLETE);
assign tx_success              = (state == COMPLETE) && !frame_corrupted;

assign stuffing_active         = (state == SOF || state == ID || state == RTR || state == CONTROL || state == DATA || state == CRC) || stuff_bit_inserted;

assign ack_error               = ack_error_r;
assign form_error              = form_error_r;

assign current_state           = state;

// Bosch fault-confinement rule 3 exception 2 applies only to the
// recessive stuff bit immediately before RTR, not every arbitration stuff bit.
assign arbitration_stuff_error = (state == RTR) && stuff_bit_inserted &&
                                 (stuff_bit_value == 1'b1) && (can_rx_sync == 1'b0);

assign stuff_bit               = stuff_bit_inserted;


// ============================================================================
// Bit Stuffing Sub-Module (kept separate)
// ============================================================================

bit_stuffing u_bit_stuffing (
    .clock               (clock),
    .reset_n             (reset_n),
    .enable              (tx_active),
    .bit_start           (bit_start),
    .stuffing_active     (stuffing_active),
    .tx_bit_raw          (tx_bit_raw),
    .stuff_bit_inserted  (stuff_bit_inserted),
    .stuff_bit_value     (stuff_bit_value),
    .stuff_counter       (stuff_counter)
);

endmodule
