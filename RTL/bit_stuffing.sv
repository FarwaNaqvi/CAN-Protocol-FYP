module bit_stuffing (
    input logic        clock,
    input logic        reset_n,
    input logic        enable,

    input logic        bit_start,
    input logic        stuffing_active,
    input logic        tx_bit_raw,

    output logic       stuff_bit_inserted,
    output logic       stuff_bit_value,  
    output logic [2:0] stuff_counter
);

logic [2:0] counter;

logic       first_bit;

logic       last_bit;

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        counter            <= 3'd0;
        first_bit          <= 1'b1;
        last_bit           <= 1'b1;
        stuff_bit_inserted <= 1'b0;
        stuff_bit_value    <= 1'b1;
    end
    else if (!enable) begin
        counter            <= 3'd0;
        first_bit          <= 1'b1;
        last_bit           <= 1'b1;
        stuff_bit_inserted <= 1'b0;
        stuff_bit_value    <= 1'b1;
    end
    else if (!stuffing_active) begin
        counter            <= 3'd0;
        first_bit          <= 1'b1;
        last_bit           <= 1'b1;
        stuff_bit_inserted <= 1'b0;
        stuff_bit_value    <= 1'b1;
    end
    else begin
        if (bit_start) begin
            if (stuff_bit_inserted) begin
                stuff_bit_inserted <= 1'b0;
                counter            <= 3'd1;
                last_bit           <= stuff_bit_value;
            end
            else if (first_bit) begin
                last_bit  <= tx_bit_raw;
                counter   <= 3'd1;
                first_bit <= 1'b0;
            end
            else begin
                if (tx_bit_raw == last_bit) begin
                    if (counter == 3'd4) begin
                        stuff_bit_inserted <= 1'b1;
                        stuff_bit_value    <= ~(tx_bit_raw);
                    end
                    else begin
                        counter  <= counter + 3'd1;
                        last_bit <= tx_bit_raw;
                    end
                end
                else begin
                    counter  <= 3'd1;
                    last_bit <= tx_bit_raw;
                end
            end
        end
    end
end

assign stuff_counter = counter;

endmodule



