"""Generate 6 bit-exact real-weight RTL architectures (Stories260K Layer-0 W_Q 16x64):
  1. arch1a_sram_mac      : Programmable writeable weight RAM + 16-lane general INT8 MAC (64 cyc/mat)
  2. arch2_mask_rom_mac   : Read-only combinational Mask-ROM (no write port) + 16-lane general MAC (64 cyc/mat)
  3. arch3_fixed_lut4_mac : Fixed constant weight mux + 4-row parallel general INT8 MAC (16 cyc/mat)
  4. arch4_hardwired_csd  : Hardwired constant CSD shift-add spatial array, baked INT8 weights (1 cyc/mat)
  5. arch5_hardwired_cse  : Hardwired fused spatial compute fabric with zero-pruning + shared odd multiples (1 cyc/mat)
  6. arch5b_hc1_3b6b_cse  : Taalas HC1 3-bit base + 4 sparse 6-bit outlier hardwired fused fabric (1 cyc/mat)
"""
import argparse
import json
from pathlib import Path
import sys
import numpy as np

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "uvm_tb" / "vcs" / "stories_rtl"))
from reference import checkpoint, weights


def to_csd(val: int):
    """Exact minimal Canonical Signed Digit representation of signed integer val."""
    if val == 0:
        return []
    sign = 1 if val > 0 else -1
    n = abs(val)
    terms = []
    bit = 0
    while n > 0:
        if n & 1:
            if n & 2:
                terms.append((-sign, bit))
                n += 1
            else:
                terms.append((sign, bit))
                n -= 1
        n >>= 1
        bit += 1
    return terms


def decompose_odd_multiples(val: int):
    """Exact decomposition of any INT8 in [-127, 127] into <=2 shifted odd multiples in {1, 3, 5, 7}.
    Returns list of (sign, odd_base, shift) where sum(sign * (odd_base << shift)) == val.
    """
    if val == 0:
        return []
    sign = 1 if val > 0 else -1
    a = abs(val)
    # Remove trailing zeros first
    tz = 0
    while (a & 1) == 0:
        a >>= 1
        tz += 1
    if a in (1, 3, 5, 7):
        return [(sign, a, tz)]
    # Search exact 2-term decomposition using bases {1, 3, 5, 7}
    bases = (1, 3, 5, 7)
    best = None
    for b1 in bases:
        for s1 in range(0, 8):
            t1 = b1 << s1
            for sg1 in (1, -1):
                rem = a - sg1 * t1
                if rem == 0:
                    return [(sign * sg1, b1, s1 + tz)]
                r_sg = 1 if rem > 0 else -1
                ra = abs(rem)
                rtz = 0
                while (ra & 1) == 0:
                    ra >>= 1
                    rtz += 1
                if ra in bases and (rtz + tz) <= 7:
                    cand = [(sign * sg1, b1, s1 + tz), (sign * r_sg, ra, rtz + tz)]
                    cost = b1 + ra
                    if best is None or cost < best[0]:
                        best = (cost, cand)
    assert best is not None, f"Failed to decompose {val}"
    check = sum(sg * (b << sh) for sg, b, sh in best[1])
    assert check == val, f"Bad decomp for {val}: {best[1]} -> {check}"
    return best[1]


def quantize_hc1_3b6b(w_fp32: np.ndarray, num_outliers: int = 4):
    """Quantize each row of real weights to 3-bit signed base [-4, +3] + top-K 6-bit signed outliers [-32, +31]."""
    rows, cols = w_fp32.shape
    w_eff = np.zeros((rows, cols), dtype=np.int64)
    w_base = np.zeros((rows, cols), dtype=np.int64)
    w_out = np.zeros((rows, cols), dtype=np.int64)
    for r in range(rows):
        row = w_fp32[r].astype(np.float64)
        idx_out = np.argsort(np.abs(row))[-num_outliers:]
        mask_out = np.zeros(cols, dtype=bool)
        mask_out[idx_out] = True
        base_max = float(np.abs(row[~mask_out]).max()) if np.any(~mask_out) else 1e-8
        scale_b = max(base_max / 3.0, 1e-8)
        for c in range(cols):
            if mask_out[c]:
                q6 = int(np.clip(np.round(row[c] / (scale_b / 4.0)), -32, 31))
                w_out[r, c] = q6
                w_eff[r, c] = q6
            else:
                q3 = int(np.clip(np.round(row[c] / scale_b), -4, 3))
                w_base[r, c] = q3
                w_eff[r, c] = q3
    return w_base, w_out, w_eff


def fmt_term_csd(var: str, sg: int, sh: int, width: int = 16) -> str:
    ext = f"{{{{{width-8}{{{var}[7]}}}}, {var}}}"
    shifted = f"($signed({ext}) <<< {sh})" if sh > 0 else f"$signed({ext})"
    return f"({shifted})" if sg > 0 else f"(-({shifted}))"


def gen_arch1_sram_mac() -> str:
    return """`timescale 1ns/1ps
// Arch 1: Programmable SRAM Weight Storage + 16-Lane General INT8 MAC (64 cycles / 16x64 matrix)
module arch1_sram_mac (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              cfg_we_i,
    input  logic [5:0]        cfg_addr_i,
    input  logic [127:0]      cfg_wdata_i,
    input  logic              start_i,
    input  logic [64*8-1:0]   act_vec_i,
    output logic              busy_o,
    output logic              valid_o,
    output logic [16*24-1:0]  out_vec_o
);
    logic [127:0] weight_ram [0:63];
    logic [64*8-1:0] act_q;
    logic [5:0] beat_q;
    logic running_q, rd_valid_q;
    logic [5:0] rd_beat_q;
    logic [127:0] w_word_q;
    logic signed [23:0] acc_q;
    logic [16*24-1:0] out_q;

    always_ff @(posedge clk) begin
        if (cfg_we_i) weight_ram[cfg_addr_i] <= cfg_wdata_i;
        w_word_q <= weight_ram[beat_q];
    end

    logic signed [23:0] beat_sum;
    always_comb begin
        logic [1:0] seg;
        seg = rd_beat_q[1:0];
        beat_sum = 24'sd0;
        for (int k = 0; k < 16; k++) begin
            logic signed [7:0] w_i, x_i;
            logic signed [15:0] prod;
            w_i = $signed(w_word_q[k*8 +: 8]);
            x_i = $signed(act_q[(seg*16 + k)*8 +: 8]);
            prod = w_i * x_i;
            beat_sum = beat_sum + {{8{prod[15]}}, prod};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            act_q <= '0; beat_q <= '0; running_q <= 1'b0; rd_valid_q <= 1'b0;
            rd_beat_q <= '0; acc_q <= '0; out_q <= '0; valid_o <= 1'b0;
        end else begin
            valid_o <= 1'b0;
            if (start_i && !running_q) begin
                act_q <= act_vec_i;
                beat_q <= 6'd0;
                running_q <= 1'b1;
                rd_valid_q <= 1'b0;
            end else if (running_q) begin
                rd_valid_q <= 1'b1;
                rd_beat_q <= beat_q;
                if (beat_q == 6'd63) running_q <= 1'b0;
                else beat_q <= beat_q + 6'd1;
            end else begin
                rd_valid_q <= 1'b0;
            end

            if (rd_valid_q) begin
                logic signed [23:0] next_acc;
                next_acc = (rd_beat_q[1:0] == 2'd0) ? beat_sum : (acc_q + beat_sum);
                acc_q <= next_acc;
                if (rd_beat_q[1:0] == 2'd3) begin
                    out_q[rd_beat_q[5:2]*24 +: 24] <= next_acc;
                    if (rd_beat_q == 6'd63) valid_o <= 1'b1;
                end
            end
        end
    end

    assign busy_o = running_q || rd_valid_q;
    assign out_vec_o = out_q;
endmodule
"""


def gen_arch2_mask_rom_mac(w_int8: np.ndarray) -> str:
    cases = []
    for r in range(16):
        for seg in range(4):
            addr = r * 4 + seg
            word = 0
            for k in range(16):
                b = int(w_int8[r, seg * 16 + k]) & 0xFF
                word |= (b << (8 * k))
            cases.append(f"            6'd{addr:2d}: rom_word = 128'h{word:032x};")
    case_body = "\n".join(cases)
    return f"""`timescale 1ns/1ps
// Arch 2: Read-Only Synthesizable Mask-ROM (No Write Port) + 16-Lane General INT8 MAC (64 cycles)
module arch2_mask_rom_mac (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              start_i,
    input  logic [64*8-1:0]   act_vec_i,
    output logic              busy_o,
    output logic              valid_o,
    output logic [16*24-1:0]  out_vec_o
);
    logic [64*8-1:0] act_q;
    logic [5:0] beat_q, rd_beat_q;
    logic running_q, rd_valid_q;
    logic [127:0] rom_word, w_word_q;
    logic signed [23:0] acc_q;
    logic [16*24-1:0] out_q;

    always_comb begin
        unique case (beat_q)
{case_body}
            default: rom_word = 128'd0;
        endcase
    end

    always_ff @(posedge clk) w_word_q <= rom_word;

    logic signed [23:0] beat_sum;
    always_comb begin
        logic [1:0] seg;
        seg = rd_beat_q[1:0];
        beat_sum = 24'sd0;
        for (int k = 0; k < 16; k++) begin
            logic signed [7:0] w_i, x_i;
            logic signed [15:0] prod;
            w_i = $signed(w_word_q[k*8 +: 8]);
            x_i = $signed(act_q[(seg*16 + k)*8 +: 8]);
            prod = w_i * x_i;
            beat_sum = beat_sum + {{{{8{{prod[15]}}}}, prod}};
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            act_q <= '0; beat_q <= '0; running_q <= 1'b0; rd_valid_q <= 1'b0;
            rd_beat_q <= '0; acc_q <= '0; out_q <= '0; valid_o <= 1'b0;
        end else begin
            valid_o <= 1'b0;
            if (start_i && !running_q) begin
                act_q <= act_vec_i;
                beat_q <= 6'd0;
                running_q <= 1'b1;
                rd_valid_q <= 1'b0;
            end else if (running_q) begin
                rd_valid_q <= 1'b1;
                rd_beat_q <= beat_q;
                if (beat_q == 6'd63) running_q <= 1'b0;
                else beat_q <= beat_q + 6'd1;
            end else begin
                rd_valid_q <= 1'b0;
            end

            if (rd_valid_q) begin
                logic signed [23:0] next_acc;
                next_acc = (rd_beat_q[1:0] == 2'd0) ? beat_sum : (acc_q + beat_sum);
                acc_q <= next_acc;
                if (rd_beat_q[1:0] == 2'd3) begin
                    out_q[rd_beat_q[5:2]*24 +: 24] <= next_acc;
                    if (rd_beat_q == 6'd63) valid_o <= 1'b1;
                end
            end
        end
    end

    assign busy_o = running_q || rd_valid_q;
    assign out_vec_o = out_q;
endmodule
"""


def gen_arch3_fixed_lut4_mac(w_int8: np.ndarray) -> str:
    bank_cases = []
    for lane_r in range(4):
        lines = []
        for grp in range(4):
            r = grp * 4 + lane_r
            for seg in range(4):
                idx = grp * 4 + seg
                word = 0
                for k in range(16):
                    b = int(w_int8[r, seg * 16 + k]) & 0xFF
                    word |= (b << (8 * k))
                lines.append(f"            4'd{idx:2d}: w_bank[{lane_r}] = 128'h{word:032x};")
        bank_cases.append("\n".join(lines))

    return f"""`timescale 1ns/1ps
// Arch 3: Fixed-Weight Constant LUT + 4-Row Parallel General INT8 MAC (16 cycles / 16x64 matrix)
module arch3_fixed_lut4_mac (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              start_i,
    input  logic [64*8-1:0]   act_vec_i,
    output logic              busy_o,
    output logic              valid_o,
    output logic [16*24-1:0]  out_vec_o
);
    logic [64*8-1:0] act_q;
    logic [3:0] beat_q;
    logic running_q;
    logic [127:0] w_bank [0:3];
    logic signed [23:0] acc_q [0:3];
    logic [16*24-1:0] out_q;

    always_comb begin
        unique case (beat_q)
{bank_cases[0]}
            default: w_bank[0] = 128'd0;
        endcase
        unique case (beat_q)
{bank_cases[1]}
            default: w_bank[1] = 128'd0;
        endcase
        unique case (beat_q)
{bank_cases[2]}
            default: w_bank[2] = 128'd0;
        endcase
        unique case (beat_q)
{bank_cases[3]}
            default: w_bank[3] = 128'd0;
        endcase
    end

    logic signed [23:0] row_sum [0:3];
    always_comb begin
        logic [1:0] seg;
        seg = beat_q[1:0];
        for (int rr = 0; rr < 4; rr++) begin
            row_sum[rr] = 24'sd0;
            for (int k = 0; k < 16; k++) begin
                logic signed [7:0] w_i, x_i;
                logic signed [15:0] prod;
                w_i = $signed(w_bank[rr][k*8 +: 8]);
                x_i = $signed(act_q[(seg*16 + k)*8 +: 8]);
                prod = w_i * x_i;
                row_sum[rr] = row_sum[rr] + {{{{8{{prod[15]}}}}, prod}};
            end
        end
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            act_q <= '0; beat_q <= '0; running_q <= 1'b0;
            for (int rr = 0; rr < 4; rr++) acc_q[rr] <= '0;
            out_q <= '0; valid_o <= 1'b0;
        end else begin
            valid_o <= 1'b0;
            if (start_i && !running_q) begin
                act_q <= act_vec_i;
                beat_q <= 4'd0;
                running_q <= 1'b1;
            end else if (running_q) begin
                for (int rr = 0; rr < 4; rr++) begin
                    logic signed [23:0] nxt;
                    nxt = (beat_q[1:0] == 2'd0) ? row_sum[rr] : (acc_q[rr] + row_sum[rr]);
                    acc_q[rr] <= nxt;
                    if (beat_q[1:0] == 2'd3) begin
                        out_q[(beat_q[3:2]*4 + rr)*24 +: 24] <= nxt;
                    end
                end
                if (beat_q == 4'd15) begin
                    running_q <= 1'b0;
                    valid_o <= 1'b1;
                end else begin
                    beat_q <= beat_q + 4'd1;
                end
            end
        end
    end

    assign busy_o = running_q;
    assign out_vec_o = out_q;
endmodule
"""


def gen_arch4_hardwired_csd(w_int8: np.ndarray) -> str:
    """Hardwired constant CSD shift-add spatial MAC array (zero multipliers, zero weight memory, 1 cyc throughput)."""
    row_blocks = []
    total_nonzero = 0
    total_csd_terms = 0
    for r in range(16):
        sub_assigns = []
        for g in range(4):
            terms_g = []
            for k in range(16):
                c = g * 16 + k
                w = int(w_int8[r, c])
                if w == 0:
                    continue
                total_nonzero += 1
                csd = to_csd(w)
                total_csd_terms += len(csd)
                t_strs = [fmt_term_csd(f"x_q[{c}]", sg, sh, 20) for sg, sh in csd]
                terms_g.append("(" + " + ".join(t_strs) + ")")
            expr = " + ".join(terms_g) if terms_g else "20'sd0"
            sub_assigns.append(f"        sub_s1[{r}][{g}] = {expr};")
        row_blocks.append("\n".join(sub_assigns))

    body = "\n".join(row_blocks)
    return f"""`timescale 1ns/1ps
// Arch 4: Hardwired Constant CSD Shift-Add MAC Array (Real Stories260K L0 W_Q INT8)
// Zero multipliers, zero weight memory; nonzeros={total_nonzero}/1024, CSD terms={total_csd_terms}
module arch4_hardwired_csd (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              valid_i,
    input  logic [64*8-1:0]   act_vec_i,
    output logic              valid_o,
    output logic [16*24-1:0]  out_vec_o
);
    logic signed [7:0]  x_q [0:63];
    logic               v_s1_q, v_s2_q;
    logic signed [19:0] sub_s1 [0:15][0:3];
    logic signed [19:0] sub_s2_q [0:15][0:3];
    logic [16*24-1:0]   out_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_s1_q <= 1'b0;
            for (int c = 0; c < 64; c++) x_q[c] <= 8'sd0;
        end else begin
            v_s1_q <= valid_i;
            if (valid_i) begin
                for (int c = 0; c < 64; c++) x_q[c] <= $signed(act_vec_i[c*8 +: 8]);
            end
        end
    end

    always_comb begin
{body}
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_s2_q <= 1'b0; valid_o <= 1'b0; out_q <= '0;
            for (int r = 0; r < 16; r++)
                for (int g = 0; g < 4; g++) sub_s2_q[r][g] <= 20'sd0;
        end else begin
            v_s2_q  <= v_s1_q;
            valid_o <= v_s2_q;
            if (v_s1_q) begin
                for (int r = 0; r < 16; r++)
                    for (int g = 0; g < 4; g++) sub_s2_q[r][g] <= sub_s1[r][g];
            end
            if (v_s2_q) begin
                for (int r = 0; r < 16; r++) begin
                    logic signed [23:0] sum_r;
                    sum_r = {{{{4{{sub_s2_q[r][0][19]}}}}, sub_s2_q[r][0]}} +
                            {{{{4{{sub_s2_q[r][1][19]}}}}, sub_s2_q[r][1]}} +
                            {{{{4{{sub_s2_q[r][2][19]}}}}, sub_s2_q[r][2]}} +
                            {{{{4{{sub_s2_q[r][3][19]}}}}, sub_s2_q[r][3]}} ;
                    out_q[r*24 +: 24] <= sum_r;
                end
            end
        end
    end

    assign out_vec_o = out_q;
endmodule
"""


def gen_arch5_hardwired_cse(w_mat: np.ndarray, mod_name: str, comment: str) -> str:
    """Hardwired fused spatial compute fabric with zero-pruning + shared odd multiples {1x, 3x, 5x, 7x} per input lane."""
    # Track which odd multiples are actually used per input column across all 16 rows
    used_odd = [set() for _ in range(64)]
    decomps = [[None for _ in range(64)] for _ in range(16)]
    total_nonzero = 0
    total_terms = 0
    for r in range(16):
        for c in range(64):
            w = int(w_mat[r, c])
            if w == 0:
                decomps[r][c] = []
                continue
            total_nonzero += 1
            d = decompose_odd_multiples(w)
            decomps[r][c] = d
            total_terms += len(d)
            for _, base, _ in d:
                used_odd[c].add(base)

    # Generate shared odd multiple precompute per input column
    pre_lines = []
    for c in range(64):
        pre_lines.append(f"        m1[{c}] = {{{{12{{x_q[{c}][7]}}}}, x_q[{c}]}};")
        if 3 in used_odd[c]:
            pre_lines.append(f"        m3[{c}] = (m1[{c}] <<< 1) + m1[{c}];")
        else:
            pre_lines.append(f"        m3[{c}] = 20'sd0;")
        if 5 in used_odd[c]:
            pre_lines.append(f"        m5[{c}] = (m1[{c}] <<< 2) + m1[{c}];")
        else:
            pre_lines.append(f"        m5[{c}] = 20'sd0;")
        if 7 in used_odd[c]:
            pre_lines.append(f"        m7[{c}] = (m1[{c}] <<< 3) - m1[{c}];")
        else:
            pre_lines.append(f"        m7[{c}] = 20'sd0;")

    row_blocks = []
    for r in range(16):
        sub_assigns = []
        for g in range(4):
            terms_g = []
            for k in range(16):
                c = g * 16 + k
                for sg, base, sh in decomps[r][c]:
                    bvar = f"m{base}[{c}]"
                    shifted = f"({bvar} <<< {sh})" if sh > 0 else bvar
                    terms_g.append(f"({shifted})" if sg > 0 else f"(-({shifted}))")
            expr = " + ".join(terms_g) if terms_g else "20'sd0"
            sub_assigns.append(f"        sub_s1[{r}][{g}] = {expr};")
        row_blocks.append("\n".join(sub_assigns))

    pre_body = "\n".join(pre_lines)
    row_body = "\n".join(row_blocks)
    return f"""`timescale 1ns/1ps
// {comment}
// Shared odd-multiple CSE + zero-weight pruning; nonzeros={total_nonzero}/1024, fused terms={total_terms}
module {mod_name} (
    input  logic              clk,
    input  logic              rst_n,
    input  logic              valid_i,
    input  logic [64*8-1:0]   act_vec_i,
    output logic              valid_o,
    output logic [16*24-1:0]  out_vec_o
);
    logic signed [7:0]  x_q [0:63];
    logic               v_s1_q, v_s2_q;
    logic signed [19:0] m1 [0:63], m3 [0:63], m5 [0:63], m7 [0:63];
    logic signed [19:0] sub_s1 [0:15][0:3];
    logic signed [19:0] sub_s2_q [0:15][0:3];
    logic [16*24-1:0]   out_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_s1_q <= 1'b0;
            for (int c = 0; c < 64; c++) x_q[c] <= 8'sd0;
        end else begin
            v_s1_q <= valid_i;
            if (valid_i) begin
                for (int c = 0; c < 64; c++) x_q[c] <= $signed(act_vec_i[c*8 +: 8]);
            end
        end
    end

    always_comb begin
{pre_body}
{row_body}
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            v_s2_q <= 1'b0; valid_o <= 1'b0; out_q <= '0;
            for (int r = 0; r < 16; r++)
                for (int g = 0; g < 4; g++) sub_s2_q[r][g] <= 20'sd0;
        end else begin
            v_s2_q  <= v_s1_q;
            valid_o <= v_s2_q;
            if (v_s1_q) begin
                for (int r = 0; r < 16; r++)
                    for (int g = 0; g < 4; g++) sub_s2_q[r][g] <= sub_s1[r][g];
            end
            if (v_s2_q) begin
                for (int r = 0; r < 16; r++) begin
                    logic signed [23:0] sum_r;
                    sum_r = {{{{4{{sub_s2_q[r][0][19]}}}}, sub_s2_q[r][0]}} +
                            {{{{4{{sub_s2_q[r][1][19]}}}}, sub_s2_q[r][1]}} +
                            {{{{4{{sub_s2_q[r][2][19]}}}}, sub_s2_q[r][2]}} +
                            {{{{4{{sub_s2_q[r][3][19]}}}}, sub_s2_q[r][3]}} ;
                    out_q[r*24 +: 24] <= sum_r;
                end
            end
        end
    end

    assign out_vec_o = out_q;
endmodule
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--checkpoint", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)

    p = checkpoint(args.checkpoint)
    wq0_fp32 = p["q"][0][:16, :64]  # Real trained Stories260K Layer-0 W_Q (16x64)
    w_int8, _ = weights(wq0_fp32, 8)
    _, _, w_3b6b = quantize_hc1_3b6b(wq0_fp32, num_outliers=4)

    (args.out / "arch1_sram_mac.sv").write_text(gen_arch1_sram_mac())
    (args.out / "arch2_mask_rom_mac.sv").write_text(gen_arch2_mask_rom_mac(w_int8))
    (args.out / "arch3_fixed_lut4_mac.sv").write_text(gen_arch3_fixed_lut4_mac(w_int8))
    (args.out / "arch4_hardwired_csd.sv").write_text(gen_arch4_hardwired_csd(w_int8))
    (args.out / "arch5_hardwired_cse.sv").write_text(
        gen_arch5_hardwired_cse(w_int8, "arch5_hardwired_cse", "Arch 5: Hardwired Fused Compute Fabric (INT8 CSE)")
    )
    (args.out / "arch5b_hc1_3b6b_cse.sv").write_text(
        gen_arch5_hardwired_cse(w_3b6b, "arch5b_hc1_3b6b_cse", "Arch 5b: Taalas HC1 3-bit Base + 6-bit Outlier Hardwired Fused Fabric")
    )

    # Save weights hex for arch1 SRAM loading & VCS equivalence testbench
    with (args.out / "weights_int8.hex").open("w") as f:
        for r in range(16):
            for seg in range(4):
                word = 0
                for k in range(16):
                    word |= (int(w_int8[r, seg * 16 + k]) & 0xFF) << (8 * k)
                f.write(f"{word:032x}\n")

    meta = {
        "matrix": "stories260K.bin Layer-0 W_Q [0:16, 0:64]",
        "shape": [16, 64],
        "int8_zeros": int((w_int8 == 0).sum()),
        "int8_nonzeros": int((w_int8 != 0).sum()),
        "hc1_3b6b_zeros": int((w_3b6b == 0).sum()),
        "hc1_3b6b_nonzeros": int((w_3b6b != 0).sum()),
        "w_int8": w_int8.tolist(),
        "w_3b6b": w_3b6b.tolist(),
    }
    (args.out / "weights_meta.json").write_text(json.dumps(meta, indent=2) + "\n")
    print(f"GENERATED 6 real-weight RTL architectures in {args.out}: "
          f"INT8 zeros={meta['int8_zeros']}/1024, HC1-3b6b zeros={meta['hc1_3b6b_zeros']}/1024")


if __name__ == "__main__":
    main()
