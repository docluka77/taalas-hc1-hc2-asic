#!/bin/bash
set -euo pipefail
REPO=$(cd "$(dirname "$0")/.." && pwd)
OUT="${1:-$REPO/.build/datapath_formal_out}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd -P)
cd "$REPO"

cat > "$OUT/miter_datapath.sv" << 'EOF'
`timescale 1ns/1ps
module miter_rope_equiv (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [15:0] x_i, y_i, cos_i, sin_i
);
    reg f_init = 1'b1;
    always_ff @(posedge clk) f_init <= 1'b0;
    always_comb assume (f_init ? !rst_n : rst_n);

    logic v1, v2;
    logic signed [31:0] xr1, yr1, xr2, yr2;
    rope_4mul_base  u_ref (.clk, .rst_n, .valid_i, .x_i, .y_i, .cos_i, .sin_i, .valid_o(v1), .xr_o(xr1), .yr_o(yr1));
    rope_gauss_3mul u_opt (.clk, .rst_n, .valid_i, .x_i, .y_i, .cos_i, .sin_i, .valid_o(v2), .xr_o(xr2), .yr_o(yr2));
    always_ff @(posedge clk) begin
        if (!f_init && rst_n) begin
            PROP_ROPE_VALID_EQ: assert (v1 == v2);
            if (v1) begin
                PROP_ROPE_XR_BITEXACT: assert (xr1 == xr2);
                PROP_ROPE_YR_BITEXACT: assert (yr1 == yr2);
            end
        end
    end
endmodule

module miter_rope_pipe2_equiv (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [15:0] x_i, y_i, cos_i, sin_i
);
    reg f_init = 1'b1;
    always_ff @(posedge clk) f_init <= 1'b0;
    always_comb assume (f_init ? !rst_n : rst_n);

    logic v1, v2, v1_d1;
    logic signed [31:0] xr1, yr1, xr2, yr2, xr1_d1, yr1_d1;
    rope_4mul_base        u_ref (.clk, .rst_n, .valid_i, .x_i, .y_i, .cos_i, .sin_i, .valid_o(v1), .xr_o(xr1), .yr_o(yr1));
    rope_gauss_3mul_pipe2 u_opt (.clk, .rst_n, .valid_i, .x_i, .y_i, .cos_i, .sin_i, .valid_o(v2), .xr_o(xr2), .yr_o(yr2));
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin v1_d1 <= 1'b0; xr1_d1 <= '0; yr1_d1 <= '0; end
        else begin v1_d1 <= v1; xr1_d1 <= xr1; yr1_d1 <= yr1; end
    end
    always_ff @(posedge clk) begin
        if (!f_init && rst_n) begin
            PROP_ROPE_P2_VALID_EQ: assert (v1_d1 == v2);
            if (v2) begin
                PROP_ROPE_P2_XR_BITEXACT: assert (xr1_d1 == xr2);
                PROP_ROPE_P2_YR_BITEXACT: assert (yr1_d1 == yr2);
            end
        end
    end
endmodule

module miter_mac16_equiv (
    input  logic            clk,
    input  logic            rst_n,
    input  logic            valid_i,
    input  logic [16*8-1:0] x_i, w_i
);
    reg f_init = 1'b1;
    always_ff @(posedge clk) f_init <= 1'b0;
    always_comb assume (f_init ? !rst_n : rst_n);

    logic v1, v2, v1_d1;
    logic signed [23:0] s1, s2, s1_d1;
    mac16_comb_base u_ref (.clk, .rst_n, .valid_i, .x_i, .w_i, .valid_o(v1), .sum_o(s1));
    mac16_pipe_tree u_opt (.clk, .rst_n, .valid_i, .x_i, .w_i, .valid_o(v2), .sum_o(s2));
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin v1_d1 <= 1'b0; s1_d1 <= '0; end
        else begin v1_d1 <= v1; s1_d1 <= s1; end
    end
    always_ff @(posedge clk) begin
        if (!f_init && rst_n) begin
            PROP_MAC16_VALID_EQ: assert (v1_d1 == v2);
            if (v2) PROP_MAC16_SUM_BITEXACT: assert (s1_d1 == s2);
        end
    end
endmodule

module miter_scale_pipe2_equiv (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               valid_i,
    input  logic signed [31:0] dot_i, scale_i
);
    reg f_init = 1'b1;
    always_ff @(posedge clk) f_init <= 1'b0;
    always_comb assume (f_init ? !rst_n : rst_n);

    logic v1, v2, v1_d1;
    logic signed [31:0] o1, o2, o1_d1;
    scale_int32_base  u_ref (.clk, .rst_n, .valid_i, .dot_i, .scale_i, .valid_o(v1), .out_o(o1));
    scale_int32_pipe2 u_opt (.clk, .rst_n, .valid_i, .dot_i, .scale_i, .valid_o(v2), .out_o(o2));
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin v1_d1 <= 1'b0; o1_d1 <= '0; end
        else begin v1_d1 <= v1; o1_d1 <= o1; end
    end
    always_ff @(posedge clk) begin
        if (!f_init && rst_n) begin
            PROP_SCALE_VALID_EQ: assert (v1_d1 == v2);
            if (v2) PROP_SCALE_OUT_BITEXACT: assert (o1_d1 == o2);
        end
    end
endmodule
EOF

for item in "miter_mac16_equiv 5" "miter_rope_equiv 4" "miter_rope_pipe2_equiv 5" "miter_scale_pipe2_equiv 5"; do
  set -- $item
  top=$1; steps=$2
  echo "=== Proving $top (Bitwuzla BMC $steps steps) ==="
  yosys -p "
    read_verilog -sv -formal experiments/datapath_opt/datapath_variants.sv $OUT/miter_datapath.sv
    prep -top $top
    async2sync; opt -full; dffunmap; opt_clean
    write_smt2 -wires $OUT/${top}.smt2
  " > "$OUT/${top}.ys.log" 2>&1
  NA=$(grep -c '; yosys-smt2-assert' "$OUT/${top}.smt2" || true)
  test "$NA" -ge 2
  timeout 180 yosys-smtbmc -s bitwuzla -t "$steps" --presat "$OUT/${top}.smt2" > "$OUT/${top}.smt.log" 2>&1 \
    && echo "PASS_${top} (asserts=$NA)" || echo "TIMEOUT_OR_FAIL_${top}"
done
echo "DATAPATH_FORMAL_DONE"
