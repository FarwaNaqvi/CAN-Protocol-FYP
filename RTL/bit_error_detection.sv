module bit_error_detection (

    input logic        clock,
    input logic        reset_n,
    input logic        enable,

//  To Monitor the current bit transmitted by TX
    input logic        tx_active,
    input logic        tx_bit,

//  To compare the bit transmitted with the bit that appeared on synchronized Can bus
    input logic        can_rx_sync,

    input logic        sample_point,
    input logic        bit_start,

//  Current State of Tx Controller (SOF -> EOF)
    input logic [3:0]  current_state,

//  For Bit Error Exception 2
    input logic        error_passive,
    input logic        error_flag,

    output logic       bit_error,
    output logic       bit_error_during_flag,
    output logic [3:0] bit_error_state
);

localparam [3:0] ID  = 4'd2;
localparam [3:0] RTR = 4'd3;
localparam [3:0] ACK = 4'd8;

// Recessive Bit is Transmitted by Can-Tx Controller (For Bit Error Exception 1 and 2)
logic  tx_recessive;
assign tx_recessive = tx_bit;

// Dominant Bit is seen on Can-Rx Bus (For Bit Error Exception 1 and 2)
logic  rx_dominant;
assign rx_dominant  = ~can_rx_sync;

// Bit Mismatch Detection
logic  mismatch;
assign mismatch = (tx_bit != can_rx_sync);


// =================================================================================
// Exception 1: Arbitration field or ACK slot Sending recessive, monitoring dominant
//              during arbitration or ACK is NOT a bit error per CAN 2.0A spec.
// =================================================================================

logic exception_1;

always_comb begin
    exception_1 = 1'b0;
    if (tx_recessive && rx_dominant) begin
        case (current_state)
            ID, RTR, ACK: exception_1 = 1'b1;
            default:      exception_1 = 1'b0;
        endcase
    end
end


// =================================================================================
// Exception 2: A transmitter sending a passive error flag (recessive) and detecting
//              dominant does not interpret this as a bit error.
// =================================================================================

logic  exception_2;
assign exception_2 = (error_passive && error_flag && tx_recessive && rx_dominant);


// Exception Active
logic  exception_active;
assign exception_active = exception_1 || exception_2;


// Bit Error Detection Logic
logic  bit_error_c;
assign bit_error_c = enable               &&
                     tx_active            &&
                     sample_point         &&
                     mismatch             &&
                     !exception_active;

// Bit Error During Error Active Flag
logic  bit_error_during_flag_c;
assign bit_error_during_flag_c = bit_error_c && error_flag && !error_passive;


always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        bit_error             <= 1'b0;
        bit_error_during_flag <= 1'b0;
        bit_error_state       <= 4'd0;
    end
    else if (!enable || !tx_active) begin
        bit_error             <= 1'b0;
        bit_error_during_flag <= 1'b0;
        bit_error_state       <= 4'd0;
    end
    else if (bit_start) begin
        bit_error             <= 1'b0;
        bit_error_during_flag <= 1'b0;
    end
    else if (bit_error_c) begin
        bit_error             <= 1'b1;
        bit_error_during_flag <= bit_error_during_flag_c;
        bit_error_state       <= current_state;
    end
end

endmodule
