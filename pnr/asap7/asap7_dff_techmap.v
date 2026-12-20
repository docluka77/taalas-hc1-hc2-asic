// =============================================================================
// File:        pnr/asap7/asap7_dff_techmap.v
// Description: Polarity-exact Yosys DFF techmap for open ASAP7 7nm RVT
//              inverting-output flip-flop cells (`DFFHQNx1`, `DFFLQNx1`,
//              `DFFASRHQNx1`).
//
// Why this file exists:
//   Yosys 0.53 `dfflibmap` swaps `SETN` and `RESETN` when mapping async-reset
//   flip-flops to `DFFASRHQNx1_ASAP7_75t_R` (whose Liberty models internal
//   inverting storage `ff(IQN, IQNN)` with `next_state: !D`, `clear: !SETN`,
//   `preset: !RESETN`, `pin(QN): IQN`), causing every async-reset FF to reset
//   to 1 instead of 0. This bug was caught by 3-corner SDF GLS + Zero-Waiver
//   Synopsys Formality on `taalas_c2c_link_trainer`.
//
// Usage:
//   dfflegalize -cell $_DFF_P_ 01 -cell $_DFF_N_ 01 -cell $_DFF_PN0_ 01 \
//               -cell $_DFF_PN1_ 01 -cell $_DFFSR_PNN_ 01
//   techmap -map pnr/asap7/asap7_dff_techmap.v
//   opt_clean -purge
//   abc ...
//
// Using gate-level `$_NOT_` lets ABC fold the D-input inversion directly into
// upstream combinational logic (zero extra Q-side inverters, non-inverted Q
// polarity, 100% automatic Zero-Waiver Formality matching against RTL).
// =============================================================================

module \$_DFF_P_ (input D, C, output Q);
  wire d_inv;
  \$_NOT_ u_inv (.A(D), .Y(d_inv));
  DFFHQNx1_ASAP7_75t_R _TECHMAP_REPLACE_ (.CLK(C), .D(d_inv), .QN(Q));
endmodule

module \$_DFF_N_ (input D, C, output Q);
  wire d_inv;
  \$_NOT_ u_inv (.A(D), .Y(d_inv));
  DFFLQNx1_ASAP7_75t_R _TECHMAP_REPLACE_ (.CLK(C), .D(d_inv), .QN(Q));
endmodule

module \$_DFF_PN0_ (input D, C, R, output Q);
  wire d_inv;
  \$_NOT_ u_inv (.A(D), .Y(d_inv));
  DFFASRHQNx1_ASAP7_75t_R _TECHMAP_REPLACE_ (.CLK(C), .D(d_inv), .SETN(R), .RESETN(1'b1), .QN(Q));
endmodule

module \$_DFF_PN1_ (input D, C, R, output Q);
  wire d_inv;
  \$_NOT_ u_inv (.A(D), .Y(d_inv));
  DFFASRHQNx1_ASAP7_75t_R _TECHMAP_REPLACE_ (.CLK(C), .D(d_inv), .RESETN(R), .SETN(1'b1), .QN(Q));
endmodule

module \$_DFFSR_PNN_ (input D, C, R, S, output Q);
  wire d_inv;
  \$_NOT_ u_inv (.A(D), .Y(d_inv));
  DFFASRHQNx1_ASAP7_75t_R _TECHMAP_REPLACE_ (.CLK(C), .D(d_inv), .SETN(R), .RESETN(S), .QN(Q));
endmodule
