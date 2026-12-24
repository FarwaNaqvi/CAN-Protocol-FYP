module bit_destuffing (
    input logic     clock,
    input logic     reset_n,
    input logic     enable,

    input logic     can_rx_sync,

    input logic     sample_point,

    input logic     destuffing_active,

    output logic    destuffed_bit_valid,
    output logic    destuffed_bit_value,
    output logic    stuff_error,
    output logic    destuffing_pending
);

logic [2:0] counter;
logic       first_bit;
logic       last_bit;
logic       stuff_bit_expected;

assign destuffing_pending = stuff_bit_expected;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        counter            <= 3'd0;
        first_bit          <= 1'b1;
        last_bit           <= 1'b1;
        stuff_bit_expected <= 1'b0;
        stuff_error        <= 1'b0;
    end
    else if (!enable) begin
        counter            <= 3'd0;
        first_bit          <= 1'b1;
        last_bit           <= 1'b1;
        stuff_bit_expected <= 1'b0;
        stuff_error        <= 1'b0;
    end
    else if (!destuffing_active) begin
        counter            <= 3'd0;
        first_bit          <= 1'b1;
        last_bit           <= 1'b1;
        stuff_bit_expected <= 1'b0;
        stuff_error        <= 1'b0;
    end
    else if (sample_point && !stuff_error) begin
        if (stuff_bit_expected) begin
            stuff_bit_expected <= 1'b0;
            if (can_rx_sync == ~last_bit) begin
                counter  <= 3'd1;
                last_bit <= can_rx_sync;
            end
            else begin
                stuff_error <= 1'b1;
            end
        end
        else if (first_bit) begin
            // Destuffing becomes active on the first arbitration bit. Include
            // the preceding dominant SOF in the initial run-length history.
            counter   <= (can_rx_sync == 1'b0) ? 3'd2 : 3'd1;
            last_bit  <= can_rx_sync;
            first_bit <= 1'b0;
        end
        else begin
            if (can_rx_sync == last_bit) begin
                if (counter == 3'd4) begin
                    stuff_bit_expected <= 1'b1;
                    counter            <= 3'd5;
                end
                else begin
                    counter <= counter + 3'd1;
                end
            end
            else begin
                counter  <= 3'd1;
                last_bit <= can_rx_sync;
            end
        end
    end
end

always_comb begin
    destuffed_bit_valid = 1'b0;
    destuffed_bit_value = can_rx_sync;

    if (enable && sample_point && destuffing_active) begin
        if (stuff_bit_expected)
            destuffed_bit_valid = 1'b0;
        else
            destuffed_bit_valid = 1'b1;
    end
    else if (enable && sample_point && !destuffing_active) begin
        destuffed_bit_valid = 1'b1;
    end
end

endmodule
