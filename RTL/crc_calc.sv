module crc_calc (
    input  logic clock,
    input  logic reset_n,
    input  logic enable,
    input  logic init,

    input  logic tx_bit_raw,

    output logic [14:0] crc_calc
);

// CAN CRC-15 polynomial
localparam [14:0] CRC_POLYNOMIAL = 15'h4599;

logic  crcnxt;
assign crcnxt = tx_bit_raw ^ crc_calc[14];

always_ff @(posedge clock or negedge reset_n) begin
    if (!reset_n) begin
        crc_calc <= 15'h0;
    end
    else if (init) begin
        crc_calc <= 15'h0;
    end
    else if (enable) begin
        crc_calc <= crcnxt ? ({crc_calc[13:0], 1'b0} ^ CRC_POLYNOMIAL)
                               :  {crc_calc[13:0], 1'b0};
    end
end

endmodule
