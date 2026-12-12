// Actual 72/64 code used in both banks of taalas_kv_pair_sram.
module codec(input logic [63:0] data, input logic [71:0] fault,
             output logic [73:0] result);
    import taalas_sram_ecc_pkg::*;
    wire [71:0] word_in = {secded_encode_72_64(data),data} ^ fault;
    assign result = secded_decode_72_64(word_in[63:0],word_in[71:64]);
endmodule
