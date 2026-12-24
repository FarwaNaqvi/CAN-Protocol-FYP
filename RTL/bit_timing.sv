module bit_timing (
    input  logic       clock,
    input  logic       reset_n,
    input  logic       enable,

    input  logic       can_rx,

    input  logic [5:0] prescaler,
    input  logic [3:0] prop_seg,
    input  logic [3:0] phase_seg1,
    input  logic [3:0] phase_seg2,
    input  logic [3:0] rjw,

    input  logic       tx_active,
    input  logic       tx_dominant,

    output logic       can_rx_sync,
    output logic       sample_point,
    output logic       bit_start,
    output logic       bus_idle,
    output logic       sof_detected
);

logic       config_valid;
logic [4:0] total_bit_tq;
logic [1:0] current_segment;

// ============================================================================
// Segment Encoding
// ============================================================================

localparam logic [1:0] SYNC_SEG   = 2'b00,
                       PROP_SEG   = 2'b01,
                       PHASE_SEG1 = 2'b10,
                       PHASE_SEG2 = 2'b11;

localparam LENGTHEN = 1'b0;
localparam SHORTEN  = 1'b1;

// ============================================================================
// Total Bit Quantas & Configuration Validation
// ============================================================================

assign total_bit_tq = 5'd1 + {1'b0, prop_seg} + {1'b0, phase_seg1} + {1'b0, phase_seg2};

assign config_valid =  enable                     &&      (prescaler  >= 6'd1)     &&
                      (total_bit_tq    >= 5'd8)   &&      (total_bit_tq <= 5'd25)  &&
                      (prop_seg        >= 4'd1)   &&      (prop_seg   <= 4'd8)     &&
                      (phase_seg1      >= 4'd1)   &&      (phase_seg1 <= 4'd8)     &&
                      (phase_seg2      >= 4'd2)   &&      (phase_seg2 <= 4'd8)     &&
                      (phase_seg2 >= phase_seg1)  &&      (rjw >= 4'd1)            &&      
                      (rjw <= 4'd4)               &&      (rjw <= phase_seg1);

// ============================================================================
// 2-FF CAN-RX Bus Synchronizer + Falling Edge Detection
// ============================================================================

logic sync_stage1, sync_stage2, sync_stage3;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        sync_stage1 <= 1'b1;
        sync_stage2 <= 1'b1;
        sync_stage3 <= 1'b1;
    end
    else if (!enable) begin
        sync_stage1 <= 1'b1;
        sync_stage2 <= 1'b1;
        sync_stage3 <= 1'b1;
    end
    else begin
        sync_stage1 <= can_rx;
        sync_stage2 <= sync_stage1;
        sync_stage3 <= sync_stage2;
    end
end

assign can_rx_sync = sync_stage2;

logic  falling_edge;
assign falling_edge = sync_stage3 && ~sync_stage2;

// ============================================================================
// TQ Generator (BAUD RATE)
// ============================================================================
logic [5:0] tq_counter;
logic       tq_pulse;
logic       apply_hard_sync;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        tq_counter <= 6'd0;
        tq_pulse   <= 1'b0;
    end
    else if (!enable || prescaler == 6'd0 || apply_hard_sync) begin
        tq_counter <= 6'd0;
        tq_pulse   <= 1'b0;
    end
    else if (tq_counter >= prescaler - 6'd1) begin
        tq_counter <= 6'd0;
        tq_pulse   <= 1'b1;
    end
    else begin
        tq_counter <= tq_counter + 6'd1;
        tq_pulse   <= 1'b0;
    end
end

// ============================================================================
// Sampled Bit (current synchronized bit sampled at sample point)
// ============================================================================

logic sampled_bit;
always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        sampled_bit <= 1'b1;
    end
    else if (!enable) begin
        sampled_bit <= 1'b1;
    end
    else if (sample_point) begin
        sampled_bit <= can_rx_sync;
    end
end

// ============================================================================
// Bus Idle Detection (11 consecutive recessive bits)
// ============================================================================

logic [3:0] idle_counter;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        idle_counter <= 4'd0;
        bus_idle     <= 1'b0;
    end
    else if (!enable) begin
        idle_counter <= 4'd0;
        bus_idle     <= 1'b0;
    end
    else begin
        if (apply_hard_sync) begin
            idle_counter <= 4'd0;
            bus_idle     <= 1'b0;
        end
        else if (bit_start) begin
            if (sampled_bit == 1'b1) begin
                if (idle_counter < 4'd11) begin
                    idle_counter <= idle_counter + 4'd1;
                    if (idle_counter == 4'd10) begin
                        bus_idle <= 1'b1;
                    end
                end
            end
            else begin
                idle_counter <= 4'd0;
                bus_idle     <= 1'b0;
            end
        end
    end
end

// ============================================================================
// Hard Synchronization & SOF Detection
// ============================================================================

assign apply_hard_sync = falling_edge && bus_idle && enable && !tx_active;
assign sof_detected    = falling_edge && bus_idle && enable;

// ============================================================================
// Phase Error
// ============================================================================

logic [4:0] quanta_counter;
logic [4:0] edge_position;
logic [4:0] error_magnitude;
logic       error_positive;

// Edge position
always_comb begin
    case (current_segment)
        SYNC_SEG:   edge_position = quanta_counter;
        PROP_SEG:   edge_position = 5'd1 + quanta_counter;
        PHASE_SEG1: edge_position = 5'd1 + {1'b0, prop_seg} + quanta_counter;
        PHASE_SEG2: edge_position = 5'd1 + {1'b0, prop_seg} + {1'b0, phase_seg1} + quanta_counter;
        default:    edge_position = 5'd0;
    endcase
end

always_comb begin
    error_magnitude = 5'd0;
    error_positive  = 1'b0;
    case (current_segment)
        SYNC_SEG: begin
            error_magnitude = 5'd0;
            error_positive  = 1'b0;
        end
        PROP_SEG, PHASE_SEG1: begin
            error_magnitude = edge_position;
            error_positive  = 1'b1;
        end
        PHASE_SEG2: begin
            error_magnitude = total_bit_tq - edge_position;
            error_positive  = 1'b0;
        end
        default: begin
            error_magnitude = 5'd0;
            error_positive  = 1'b0;
        end
    endcase
end

// ============================================================================
// Resynchronization Rules
// ============================================================================

// Sync Rule 1: Only one sync can be applied on single bit
logic sync_applied;

// Sync Rule 2: Edge qualifies for resync if current bus value differs from previous bus value
logic  value_differs;
assign value_differs = (sampled_bit != can_rx_sync);

// Sync Rule 4: transmitter driving dominant won't resync on positive phase error
logic  tx_exception;
assign tx_exception = tx_active && tx_dominant && error_positive;

// ============================================================================
// Qualifying edge for resynchronization
// ============================================================================

logic resync_edge;
assign resync_edge = falling_edge                  &&
                     !apply_hard_sync              &&
                     !sync_applied                 &&
                     value_differs                 &&
                     (current_segment != SYNC_SEG) &&
                     !tx_exception                 &&
                     enable;

// ============================================================================
// Resync Adjustment Latching & Bypass
// ============================================================================

logic [3:0] resync_adjustment;
logic       resync_required;
logic       resync_direction;

logic [3:0] effective_resync_adjustment;
logic       effective_resync_required;
logic       effective_resync_direction;

always_comb begin
    if (resync_edge) begin
        effective_resync_required  = 1'b1;
        effective_resync_direction = ~(error_positive);
        if (error_magnitude <= {1'b0, rjw}) begin
            effective_resync_adjustment = error_magnitude;
        end
        else begin
            effective_resync_adjustment = rjw;
        end
    end
    else begin
        effective_resync_required   = resync_required;
        effective_resync_direction  = resync_direction;
        effective_resync_adjustment = resync_adjustment;
    end
end

// ============================================================================
// Adjusted Segment Length
// ============================================================================

logic [4:0] adjusted_length;

always_comb begin
    case (current_segment)
        SYNC_SEG: begin
            adjusted_length = 5'd1;
        end
        PROP_SEG: begin
            adjusted_length = {1'b0, prop_seg};
        end
        PHASE_SEG1: begin
            if (effective_resync_required &&effective_resync_direction == LENGTHEN) begin
                adjusted_length = {1'b0, phase_seg1} + {1'b0, effective_resync_adjustment};
            end
            else begin
                adjusted_length = {1'b0, phase_seg1};
            end
        end
        PHASE_SEG2: begin
            if (effective_resync_required && effective_resync_direction == SHORTEN) begin
                if ({1'b0, phase_seg2} > {1'b0, effective_resync_adjustment}) begin
                    adjusted_length = {1'b0, phase_seg2} - {1'b0, effective_resync_adjustment};
                end
                else begin
                    adjusted_length = 5'd2;
                end
                if (adjusted_length < 5'd2) begin
                    adjusted_length = 5'd2;
                end
            end
            else begin
                adjusted_length = {1'b0, phase_seg2};
            end
        end
        default: adjusted_length = 5'd1;
    endcase
end

logic  segment_done;
assign segment_done = (quanta_counter >= adjusted_length - 5'd1);

// ============================================================================
// FSM
// ============================================================================

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        current_segment   <= SYNC_SEG;
        quanta_counter    <= 5'd0;
        sample_point      <= 1'b0;
        bit_start         <= 1'b0;
        resync_required   <= 1'b0;
        resync_direction  <= LENGTHEN;
        resync_adjustment <= 4'd0;
        sync_applied      <= 1'b0;
    end
    else if (!enable || !config_valid) begin
        current_segment   <= SYNC_SEG;
        quanta_counter    <= 5'd0;
        sample_point      <= 1'b0;
        bit_start         <= 1'b0;
        resync_required   <= 1'b0;
        resync_direction  <= LENGTHEN;
        resync_adjustment <= 4'd0;
        sync_applied      <= 1'b0;
    end
    else if (apply_hard_sync) begin
        current_segment   <= SYNC_SEG;
        quanta_counter    <= 5'd0;
        sample_point      <= 1'b0;
        bit_start         <= 1'b0;
        resync_required   <= 1'b0;
        resync_direction  <= 1'b0;
        resync_adjustment <= 4'd0;
        sync_applied      <= 1'b1;
    end
    else if (tq_pulse) begin
        sample_point <= 1'b0;
        bit_start    <= 1'b0;
        if (resync_edge) begin
            resync_required  <= 1'b1;
            resync_direction <= ~(error_positive);
            if (error_magnitude <= {1'b0, rjw}) begin
                resync_adjustment <= error_magnitude;
            end
            else begin
                resync_adjustment <= rjw;
            end
            sync_applied <= 1'b1;
        end
        if (segment_done) begin
            case (current_segment)
                SYNC_SEG: begin
                    current_segment <= PROP_SEG;
                    quanta_counter  <= 5'd0;
                end
                PROP_SEG: begin
                    current_segment <= PHASE_SEG1;
                    quanta_counter  <= 5'd0;
                end
                PHASE_SEG1: begin
                    current_segment <= PHASE_SEG2;
                    quanta_counter  <= 5'd0;
                    sample_point    <= 1'b1;
                end
                PHASE_SEG2: begin
                    current_segment   <= SYNC_SEG;
                    quanta_counter    <= 5'd0;
                    bit_start         <= 1'b1;
                    resync_required   <= 1'b0;
                    resync_direction  <= 1'b0;
                    resync_adjustment <= 4'd0;
                    sync_applied      <= 1'b0;
                end
                default: begin
                    current_segment   <= SYNC_SEG;
                    quanta_counter    <= 5'd0;
                end
            endcase
        end
        else begin
            quanta_counter <= quanta_counter + 5'd1;
        end
    end
    else begin
        sample_point <= 1'b0;
        bit_start    <= 1'b0;
        if (resync_edge) begin
            resync_required  <= 1'b1;
            resync_direction <= ~(error_positive);
            if (error_magnitude <= {1'b0, rjw}) begin
                resync_adjustment <= error_magnitude;
            end
            else begin
                resync_adjustment <= rjw;
            end
            sync_applied <= 1'b1;
        end
    end
end

endmodule



