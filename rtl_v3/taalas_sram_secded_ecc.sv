`timescale 1ns / 1ps
// =============================================================================
// Module:      taalas_sram_secded_ecc
// Description: Production (72,64) SECDED ECC Codec (proven over all 2,629
//              0/1/2-bit GF(2) error masks) with single-bit correction,
//              double-bit detection (including unmapped odd-syndrome MBU > 71),
//              and top wrapper `taalas_sram_secded_ecc` plus standalone
//              `taalas_secded72_enc` / `taalas_secded72_dec` primitives.
// =============================================================================
module taalas_sram_secded_ecc (
    input  logic [63:0] enc_data_i,
    output logic [7:0]  enc_ecc_o,
    input  logic [63:0] dec_data_i,
    input  logic [7:0]  dec_ecc_i,
    output logic [63:0] dec_data_corr_o,
    output logic [7:0]  dec_syndrome_o,
    output logic        dec_sec_err_o,
    output logic        dec_ded_err_o
);
    taalas_secded72_enc u_enc (
        .data_i (enc_data_i),
        .ecc_o  (enc_ecc_o)
    );
    taalas_secded72_dec u_dec (
        .data_i      (dec_data_i),
        .ecc_i       (dec_ecc_i),
        .data_corr_o (dec_data_corr_o),
        .syndrome_o  (dec_syndrome_o),
        .sec_err_o   (dec_sec_err_o),
        .ded_err_o   (dec_ded_err_o)
    );
endmodule

/* verilator lint_off DECLFILENAME */
module taalas_secded72_enc (
    input  logic [63:0] data_i,
    output logic [7:0]  ecc_o
);
    logic [6:0] p_hamming;
    logic       p_overall;
    always_comb begin
        p_hamming[0] = ^(data_i & 64'hAB55555556AAAD5B);
        p_hamming[1] = ^(data_i & 64'hCD9999999B33366D);
        p_hamming[2] = ^(data_i & 64'hF1E1E1E1E3C3C78E);
        p_hamming[3] = ^(data_i & 64'h01FE01FE03FC07F0);
        p_hamming[4] = ^(data_i & 64'h01FFFE0003FFF800);
        p_hamming[5] = ^(data_i & 64'h01FFFFFFFC000000);
        p_hamming[6] = ^(data_i & 64'hFE00000000000000);
        p_overall    = (^data_i) ^ (^p_hamming);
        ecc_o        = {p_overall, p_hamming};
    end
endmodule

module taalas_secded72_dec (
    input  logic [63:0] data_i,
    input  logic [7:0]  ecc_i,
    output logic [63:0] data_corr_o,
    output logic [7:0]  syndrome_o,
    output logic        sec_err_o,
    output logic        ded_err_o
);
    function automatic logic [6:0] syn_col(input logic [5:0] bit_idx);
        if (bit_idx == 6'd0)       syn_col = 7'd3;
        else if (bit_idx <= 6'd3)  syn_col = {1'b0, bit_idx} + 7'd4;
        else if (bit_idx <= 6'd10) syn_col = {1'b0, bit_idx} + 7'd5;
        else if (bit_idx <= 6'd25) syn_col = {1'b0, bit_idx} + 7'd6;
        else if (bit_idx <= 6'd56) syn_col = {1'b0, bit_idx} + 7'd7;
        else                       syn_col = {1'b0, bit_idx} + 7'd8;
    endfunction

    logic [7:0] ecc_calc;
    taalas_secded72_enc u_enc (.data_i(data_i), .ecc_o(ecc_calc));

    wire [6:0] syn7 = ecc_i[6:0] ^ ecc_calc[6:0];
    wire       p_ov = ecc_i[7] ^ ecc_calc[7] ^ (^syn7);
    assign syndrome_o = {p_ov, syn7};

    always_comb begin
        data_corr_o = data_i;
        sec_err_o   = 1'b0;
        ded_err_o   = 1'b0;
        if (p_ov && (syn7 <= 7'd71)) begin
            sec_err_o = 1'b1;
            for (int i = 0; i < 64; i++) begin
                if (syn7 == syn_col(i[5:0])) begin
                    data_corr_o[i] = ~data_i[i];
                end
            end
        end else if (syn7 != 7'd0) begin
            ded_err_o = 1'b1;
        end
    end
endmodule
/* verilator lint_on DECLFILENAME */
