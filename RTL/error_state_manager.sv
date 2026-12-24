module error_state_manager (
    input  logic       clock,
    input  logic       reset_n,
    input  logic       enable,

    input  logic       sample_point,
    input  logic       can_rx_sync,

    input  logic       tx_active,

    input  logic       bit_error,
    input  logic       stuff_error,
    input  logic       crc_error,
    input  logic       form_error,
    input  logic       ack_error,

//  Rule 2: dominant bit as first bit after sending error flag
    input  logic       dominant_after_error_flag,

//  Rule 3 Exception 1: dominant bit detected during passive error flag
    input  logic       dominant_during_passive_flag,

//  Rule 3 Exception 2: stuff error during arbitration
    input  logic       arbitration_stuff_error,

//  Rule 4/5: bit error during active error flag or overload flag
    input  logic       bit_error_during_flag,

 // Rule 6: prolonged error flags
    input  logic       prolonged_error_flag,

    input  logic       error_frame_done,

    input  logic       tx_success,
    input  logic       rx_success,

    output logic       error_active,
    output logic       error_passive,
    output logic       bus_off,

    output logic [8:0] tec,
    output logic [8:0] rec,

    output logic       error_trigger
);



// =========================================================================
// State Encoding
// =========================================================================

typedef enum logic [1:0] {
    ERROR_ACTIVE  = 2'b00,
    ERROR_PASSIVE = 2'b01,
    BUS_OFF       = 2'b10
} state_t;

state_t state;


// =========================================================================
// Bus-Off Recovery Counters (Rule 12)
// =========================================================================

logic [3:0] recessive_counter;
logic [7:0] recovery_counter;
logic       bus_recovery_success;


// =========================================================================
// Error Detection
// =========================================================================

logic        error_detected;
assign       error_detected = bit_error | stuff_error | crc_error | form_error | ack_error;


// =========================================================================
// Exception 1 Pending State
// =========================================================================

logic       ack_error_passive_pending;


// =========================================================================
// Edge Detection - Convert held signals to clean 1-clock-cycle pulses
// =========================================================================


// Previous-value registers for edge detection
logic error_detected_prev;
logic dominant_after_error_flag_prev;
logic bit_error_during_flag_prev;
logic prolonged_error_flag_prev;
logic error_frame_done_prev;
logic tx_success_prev;
logic rx_success_prev;


// 1 clock cycle pulse signals

logic error_detected_pulse;
logic dominant_after_error_flag_pulse;
logic bit_error_during_flag_pulse;
logic prolonged_error_flag_pulse;
logic error_frame_done_pulse;
logic tx_success_pulse;
logic rx_success_pulse;


always_ff @(posedge clock or negedge reset_n) begin
    if(!reset_n) begin
        error_detected_prev            <= 1'b0;
        dominant_after_error_flag_prev <= 1'b0;
        bit_error_during_flag_prev     <= 1'b0;
        prolonged_error_flag_prev      <= 1'b0;
        error_frame_done_prev          <= 1'b0;
        tx_success_prev                <= 1'b0;
        rx_success_prev                <= 1'b0;
    end
    else begin
        error_detected_prev            <= error_detected;
        dominant_after_error_flag_prev <= dominant_after_error_flag;
        bit_error_during_flag_prev     <= bit_error_during_flag;
        prolonged_error_flag_prev      <= prolonged_error_flag;
        error_frame_done_prev          <= error_frame_done;
        tx_success_prev                <= tx_success;
        rx_success_prev                <= rx_success;
    end
end


assign error_detected_pulse            = error_detected            & ~error_detected_prev;
assign dominant_after_error_flag_pulse = dominant_after_error_flag & ~dominant_after_error_flag_prev;
assign bit_error_during_flag_pulse     = bit_error_during_flag     & ~bit_error_during_flag_prev;
assign prolonged_error_flag_pulse      = prolonged_error_flag      & ~prolonged_error_flag_prev;
assign error_frame_done_pulse          = error_frame_done          & ~error_frame_done_prev;
assign tx_success_pulse                = tx_success                & ~tx_success_prev; 
assign rx_success_pulse                = rx_success                & ~rx_success_prev;


// =========================================================================
// Error Trigger Output
// =========================================================================

assign error_trigger = error_detected_pulse & (state != BUS_OFF);


// =========================================================================
// REC Accumulator
// =========================================================================

logic [8:0] rec_add;
logic       rec_sub;
logic       rec_set_to_range;

always_comb begin
    rec_add          = 9'd0;
    rec_sub          = 1'b0;
    rec_set_to_range = 1'b0;

    if (!tx_active && bit_error_during_flag_pulse && state != BUS_OFF) begin
        rec_add = rec_add + 9'd8;
    end

    else if (!tx_active && error_detected_pulse && !bit_error_during_flag && state != BUS_OFF) begin
        rec_add = rec_add + 9'd1;
    end

    else if (rx_success_pulse) begin
        if (rec > 9'd127) begin
            rec_set_to_range = 1'b1;
        end
        else if (rec > 9'd0) begin
            rec_sub = 1'b1;
        end
    end

    if (!tx_active && dominant_after_error_flag_pulse && state != BUS_OFF) begin
        rec_add = rec_add + 9'd8;
    end

    if (!tx_active && prolonged_error_flag_pulse && state != BUS_OFF) begin
        rec_add = rec_add + 9'd8;
    end
end


// =========================================================================
// TEC Accumulator
// =========================================================================

logic [8:0] tec_add;
logic       tec_sub;
logic       tec_exception_1;

always_comb begin
    tec_add         = 9'd0;
    tec_sub         = 1'b0;
    tec_exception_1 = 1'b0;

    if (tx_active && bit_error_during_flag_pulse && state != BUS_OFF) begin
        tec_add = tec_add + 9'd8;
    end

    else if (tx_active && error_detected_pulse && state != BUS_OFF) begin
        if (state == ERROR_PASSIVE && ack_error && !bit_error && !stuff_error && !crc_error && !form_error) begin
            tec_exception_1 = 1'b1;
        end
        else if (arbitration_stuff_error) begin
            ;
        end
        else begin
            tec_add = tec_add + 9'd8;
        end
    end

    else if (tx_success_pulse && tec > 9'd0) begin
        tec_sub = 1'b1;
    end

    if (tx_active && prolonged_error_flag_pulse && state != BUS_OFF) begin
        tec_add = tec_add + 9'd8;
    end

    if (error_frame_done_pulse && ack_error_passive_pending && dominant_during_passive_flag) begin
        tec_add = tec_add + 9'd8;
    end
end


// =========================================================================
// Sequential Counter Update
// =========================================================================

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        tec                       <= 9'd0;
        rec                       <= 9'd0;
        ack_error_passive_pending <= 1'd0;
    end
    else if (!enable) begin
        tec                       <= 9'd0;
        rec                       <= 9'd0;
        ack_error_passive_pending <= 1'd0;
    end
    else if (bus_recovery_success) begin
        tec                       <= 9'd0;
        rec                       <= 9'd0;
        ack_error_passive_pending <= 1'd0;
    end
    else begin

//      TEC UPDATE
        if (tec_add > 9'd0) begin
            if ((tec + tec_add) <= 9'd511) begin
                tec <= tec + tec_add;
            end
            else begin
                tec <= 9'd511; 
            end
        end

        else if (tec_sub) begin
            tec <= tec - 9'd1;
        end

//      REC UPDATE
        if (rec_add > 9'd0) begin
            if ((rec + rec_add) <= 9'd511) begin
                rec <= rec + rec_add;
            end
            else begin
                rec <= 9'd511;
            end
        end
        else if (rec_set_to_range) begin
            rec <= 9'd119;
        end
        else if (rec_sub) begin
            rec <= rec - 9'd1;
        end

//      TEC EXCEPTION 1 PENDING
        if (tec_exception_1) begin
            ack_error_passive_pending <= 1'b1;
        end
        else if (ack_error_passive_pending && error_frame_done_pulse) begin
            ack_error_passive_pending <= 1'b0;
        end
        else if (state != ERROR_PASSIVE) begin
            ack_error_passive_pending <= 1'b0;
        end

    end
end


// =========================================================================
// Fault State Machine (Rules 9, 10, 11, 12)
// =========================================================================

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        state                <= ERROR_ACTIVE;
        recessive_counter    <= 4'd0;
        recovery_counter     <= 8'd0;
        bus_recovery_success <= 1'b0;
    end
    else if (!enable) begin
        state                <= ERROR_ACTIVE;
        recessive_counter    <= 4'd0;
        recovery_counter     <= 8'd0;
        bus_recovery_success <= 1'b0;
    end
    else begin
        if (bus_recovery_success) begin
            bus_recovery_success <= 1'b0;
        end
        else begin
            case (state)

                ERROR_ACTIVE: begin
                    if (tec >= 9'd256) begin
                        state             <= BUS_OFF;
                        recessive_counter <= 4'd0;
                        recovery_counter  <= 8'd0;
                    end
                    else if (tec >= 9'd128 || rec >= 9'd128) begin
                        state <= ERROR_PASSIVE;
                    end
                end

                ERROR_PASSIVE: begin
                    if (tec >= 9'd256) begin
                        state             <= BUS_OFF;
                        recessive_counter <= 4'd0;
                        recovery_counter  <= 8'd0;
                    end
                    else if (tec < 9'd128 && rec < 9'd128) begin
                        state <= ERROR_ACTIVE;
                    end
                end

                BUS_OFF: begin
                    if (sample_point) begin
                        if (can_rx_sync == 1'b1) begin
                            if (recessive_counter < 4'd10) begin
                                recessive_counter <= recessive_counter + 4'd1;
                            end
                            else begin
                                recessive_counter <= 4'd0;
                                if (recovery_counter < 8'd127) begin
                                    recovery_counter <= recovery_counter + 8'd1;
                                end
                                else begin
                                    state                <= ERROR_ACTIVE;
                                    bus_recovery_success <= 1'b1;
                                end
                            end
                        end
                        else begin
                            recessive_counter <= 4'd0;
                        end
                    end
                end
                default: state <= ERROR_ACTIVE;
            endcase
        end
    end
end

assign error_active  = (state == ERROR_ACTIVE);
assign error_passive = (state == ERROR_PASSIVE);
assign bus_off       = (state == BUS_OFF);

endmodule