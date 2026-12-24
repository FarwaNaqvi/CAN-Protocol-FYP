module arbitration (
    input  logic       clock,
    input  logic       reset_n,
    input  logic       enable,

    input  logic       sample_point,
    input  logic       stuff_bit_inserted,

    input  logic       id_enable,
    input  logic       rtr_enable,

    input  logic       can_tx,
    input  logic       can_rx_sync,

    output logic       arbitration_lost,
    output logic       arbitration_won,
    output logic [3:0] lost_at_bit
);

typedef enum logic [1:0] {
    IDLE    = 2'b00,
    MONITOR = 2'b01,
    WON     = 2'b10,
    LOST    = 2'b11
} state_t;
state_t state;

logic [3:0] bit_position;

logic       monitoring_active;
assign      monitoring_active = (id_enable || rtr_enable);

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        state            <= IDLE;
        arbitration_lost <= 1'b0;
        arbitration_won  <= 1'b0;
        lost_at_bit      <= 4'd0;
        bit_position     <= 4'd0;
    end
    else if (!enable) begin
        state            <= IDLE;
        arbitration_lost <= 1'b0;
        arbitration_won  <= 1'b0;
        lost_at_bit      <= 4'd0;
        bit_position     <= 4'd0;
    end
    else begin
        case (state)
            IDLE: begin
                bit_position     <= 4'd0;
                arbitration_lost <= 1'b0;
                arbitration_won  <= 1'b0;
                if (monitoring_active) begin
                    state <= MONITOR;
                end
            end
            MONITOR: begin
                if (!monitoring_active) begin
                    state           <= WON;
                    arbitration_won <= 1'b1;
                end
                else if (sample_point) begin
                    if (!stuff_bit_inserted) begin
                        bit_position <= bit_position + 4'd1;
                    end
                    if (can_tx == 1'b1 && can_rx_sync == 1'b0) begin
                        state            <= LOST;
                        arbitration_lost <= 1'b1;
                        lost_at_bit      <= bit_position;
                    end
                end
            end
            WON: begin
                if (!monitoring_active) begin
                    state <= IDLE;
                    arbitration_won <= 1'b0;
                end
            end
            LOST: begin
                if (!monitoring_active) begin
                    state            <= IDLE;
                    arbitration_lost <= 1'b0;
                end
            end
            default: state <= IDLE;
        endcase
    end
end

endmodule