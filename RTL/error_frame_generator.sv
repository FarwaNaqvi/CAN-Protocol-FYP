module error_frame_generator (
    input  logic       clock,
    input  logic       reset_n,
    input  logic       enable,

    input  logic       sample_point,
    input  logic       bit_start,
    
    input  logic       can_rx_sync,

    input  logic       overload_trigger,

    input  logic       error_trigger,
    input  logic       error_passive,
    

    output logic       sending_error_flag,
    output logic       error_frame_active,
    output logic       error_frame_done,
    output logic       error_tx,

//  Rule 2: dominant bit as first bit after sending error flag
    output logic       dominant_after_error_flag,

 // Rule 6: prolonged error flags
    output logic       prolonged_error_flag,

//  Rule 3 Exception 1: dominant bit detected during passive error flag
    output logic       dominant_during_passive_flag,

//  Form Error during Error Delimiter
    output logic       error_delimiter_form_error
);


// =========================================================================
// States
// =========================================================================

typedef enum logic [2:0] {
    IDLE           = 3'd0,
    FLAG           = 3'd1,
    ECHO           = 3'd2,
    DELIMITER      = 3'd3,
    DONE           = 3'd4
} ef_state_t;

ef_state_t state;


// =========================================================================
// Internal Signals
// =========================================================================

logic [3:0] bit_counter;
logic       flag_type;
logic       pending_error;
logic       pending_overload;
logic       pending_error_passive;

logic       last_bit;

// Rule 2: first bit after flag
logic       first_bit;
logic       dominant_after_error_flag_r;

// Rule 6: count consecutive dominant bits
logic [7:0] dominant_counter;
logic       prolonged_error_r;

// Exception 1: dominant detected during the 6-bit passive flag
logic       dominant_during_passive_r;

// Form error flag
logic       form_error_r;

// Bus value latched at sample_point for use at bit_start (spec-compliant sampling)
// Dedicated register - matches bit_timing.sv sampled_bit pattern
logic       sampled_bus;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n)
        sampled_bus <= 1'b1;
    else if (!enable)
        sampled_bus <= 1'b1;
    else if (sample_point)
        sampled_bus <= can_rx_sync;
end


always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        state                       <= IDLE;
        bit_counter                 <= 4'd0;
        flag_type                   <= 1'b0;
        pending_error               <= 1'b0;
        pending_overload            <= 1'b0;
        pending_error_passive       <= 1'b0;
        last_bit                    <= 1'b1;
        first_bit                   <= 1'b0;
        dominant_after_error_flag_r <= 1'b0;
        dominant_counter            <= 8'd0;
        prolonged_error_r           <= 1'b0;
        dominant_during_passive_r   <= 1'b0;
        form_error_r                <= 1'b0;
    end
    else if (!enable) begin
        state                       <= IDLE;
        bit_counter                 <= 4'd0;
        flag_type                   <= 1'b0;
        pending_error               <= 1'b0;
        pending_overload            <= 1'b0;
        pending_error_passive       <= 1'b0;
        last_bit                    <= 1'b1;
        first_bit                   <= 1'b0;
        dominant_after_error_flag_r <= 1'b0;
        dominant_counter            <= 8'd0;
        prolonged_error_r           <= 1'b0;
        dominant_during_passive_r   <= 1'b0;
        form_error_r                <= 1'b0;
    end
    else begin
    
        // -------------------------------------------------------------
        // Rule 6: Prolonged Error Flag Tracking (Continuous Dominant)
        // Uses sampled_bus (value captured at sample_point)
        // -------------------------------------------------------------
        if (state != IDLE && state != DONE) begin
            if (bit_start) begin
                if (sampled_bus == 1'b0) begin
                    if (dominant_counter == 8'd13) begin
                        prolonged_error_r <= 1'b1;
                        dominant_counter  <= 8'd6; // Reset to 6 to pulse again 8 bits later (14, 22, 30...)
                    end
                    else begin
                        prolonged_error_r <= 1'b0;
                        dominant_counter  <= dominant_counter + 8'd1;
                    end
                end
                else begin
                    prolonged_error_r <= 1'b0;
                    dominant_counter  <= 8'd0;
                end
            end
            else begin
                prolonged_error_r <= 1'b0;
            end
        end
        else begin
            prolonged_error_r <= 1'b0;
            dominant_counter  <= 8'd0;
        end

        // -------------------------------------------------------------
        // Main State Machine
        // -------------------------------------------------------------
        case (state)
            IDLE: begin
                dominant_after_error_flag_r <= 1'b0;
                dominant_during_passive_r   <= 1'b0;
                form_error_r                <= 1'b0;

                if (error_trigger || overload_trigger) begin
                    pending_error         <= pending_error | error_trigger;
                    pending_overload      <= pending_overload | overload_trigger;
                    pending_error_passive <= error_trigger ? error_passive : pending_error_passive;
                end

                if (bit_start && (pending_error || pending_overload || error_trigger || overload_trigger)) begin
                    state                 <= FLAG;
                    bit_counter           <= 4'd0;
                    flag_type             <= (pending_overload || overload_trigger) ? 1'b0 :
                                             (pending_error ? pending_error_passive : error_passive);
                    first_bit             <= 1'b1;
                    pending_error         <= 1'b0;
                    pending_overload      <= 1'b0;
                    pending_error_passive <= 1'b0;
                end
            end
            
            FLAG: begin
                if (bit_start) begin
                    if (flag_type && sampled_bus == 1'b0) begin
                        dominant_during_passive_r <= 1'b1;
                    end
                    
                    form_error_r <= 1'b0; // Clear any previous form error

                    if (!flag_type) begin
                        // Active Error Flag: Transmit 6 dominant bits
                        if (bit_counter < 4'd5) begin
                            bit_counter <= bit_counter + 4'd1;
                        end
                        else begin
                            state <= ECHO;
                        end
                    end
                    else begin
                        // Passive Error Flag: Wait for 6 consecutive bits of equal polarity
                        if (bit_counter == 4'd0) begin
                            last_bit    <= sampled_bus;
                            bit_counter <= 4'd1;
                        end
                        else begin
                            if (sampled_bus == last_bit) begin
                                if (bit_counter == 4'd5) begin
                                    state            <= ECHO;
                                    // Rule 6 fix: reset dominant counter after passive flag
                                    // so "8th consecutive dominant FOLLOWING passive flag"
                                    // counts from 0 after flag completion (spec sec 7 Rule 6)
                                    dominant_counter <= 8'd0;
                                end
                                else begin
                                    bit_counter <= bit_counter + 4'd1;
                                end
                            end
                            else begin
                                last_bit    <= sampled_bus;
                                bit_counter <= 4'd1;
                            end
                        end
                    end
                end
            end
            
            ECHO: begin
                if (bit_start) begin
                    // Rule 2 Check on the very first bit of ECHO
                    if (first_bit && sampled_bus == 1'b0) begin
                        dominant_after_error_flag_r <= 1'b1;
                    end
                    first_bit <= 1'b0;

                    // Wait for recessive bit to begin Delimiter
                    if (sampled_bus == 1'b1) begin
                        state       <= DELIMITER;
                        bit_counter <= 4'd0;
                    end
                end
            end
            
            DELIMITER: begin
                if (bit_start) begin
                    if (sampled_bus == 1'b0) begin
                        // Form Error detected -> Start new Active Error Flag
                        state        <= FLAG;
                        bit_counter  <= 4'd0;
                        flag_type    <= 1'b0; 
                        first_bit    <= 1'b1;
                        form_error_r <= 1'b1;
                    end
                    else if (bit_counter < 4'd6) begin
                        bit_counter <= bit_counter + 4'd1;
                    end
                    else begin
                        state       <= DONE;
                        bit_counter <= 4'd0;
                    end
                end
                else begin
                    form_error_r <= 1'b0;
                end
            end
            
            DONE: begin
                state <= IDLE;
            end
            
            default: begin
                state            <= IDLE;
                pending_error    <= 1'b0;
                pending_overload <= 1'b0;
            end
        endcase
    end
end

always_comb begin
    case (state)
        FLAG: begin
            error_tx = flag_type ? 1'b1 : 1'b0;
        end
        default: begin
            error_tx = 1'b1;
        end
    endcase
end

assign error_frame_active = (state != IDLE) && (state != DONE);
assign sending_error_flag = (state == FLAG);
assign error_frame_done   = (state == DONE);

assign dominant_after_error_flag  = dominant_after_error_flag_r;
assign prolonged_error_flag       = prolonged_error_r;
assign dominant_during_passive_flag = dominant_during_passive_r;
assign error_delimiter_form_error = form_error_r;

endmodule
