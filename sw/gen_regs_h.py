#!/usr/bin/env python3
"""Generate C HAL header (sw/taalas_regs.h) from sw/taalas_csr_map.json."""
import json
from pathlib import Path


def generate(json_path: Path, out_h: Path) -> None:
    spec = json.loads(json_path.read_text(encoding="utf-8"))
    lines = [
        "/* AUTO-GENERATED FROM sw/taalas_csr_map.json — DO NOT EDIT BY HAND */",
        "#ifndef TAALAS_REGS_H",
        "#define TAALAS_REGS_H",
        "",
        "#include <stdint.h>",
        "",
        f"#define TAALAS_CHIP_ID_EXPECTED    {spec['chip_id']}U",
        f"#define TAALAS_JTAG_IDCODE_VAL     {spec['jtag_idcode']}U",
        "",
        "/* AXI4-Lite CSR Byte Offsets */",
    ]
    for r in spec["registers"]:
        lines.append(
            f"#define TAALAS_REG_{r['name']:<16s} ({r['offset']}U)  /* {r['access']:<3s} : {r['desc']} */"
        )
    lines += [
        "",
        "/* CTRL (0x0008) Bit Masks */",
        "#define TAALAS_CTRL_CORE_EN        (1U << 0)",
        "#define TAALAS_CTRL_SOFT_RST       (1U << 1)",
        "#define TAALAS_CTRL_WDT_EN         (1U << 2)",
        "#define TAALAS_CTRL_ECC_EN         (1U << 3)",
        "#define TAALAS_CTRL_CRC_RST        (1U << 4)",
        "#define TAALAS_CTRL_IRQ_EN         (1U << 5)",
        "#define TAALAS_CTRL_LOGIT_CAP_EN   (1U << 6)",
        "",
        "/* IRQ_ENABLE / IRQ_STATUS (0x0010 / 0x0014) Bit Masks */",
        "#define TAALAS_IRQ_INF_DONE        (1U << 0)",
        "#define TAALAS_IRQ_ECC_SEC         (1U << 1)",
        "#define TAALAS_IRQ_ECC_DED         (1U << 2)",
        "#define TAALAS_IRQ_WDT_TIMEOUT     (1U << 3)",
        "#define TAALAS_IRQ_MBIST_DONE      (1U << 4)",
        "#define TAALAS_IRQ_CORE_ERR_KV_DED (1U << 5)",
        "#define TAALAS_IRQ_THERMAL_EVENT   (1U << 6)",
        "#define TAALAS_IRQ_ALL             (0x7FU)",
        "",
        "/* Inline MMIO Helpers (Volatile 32-bit BAR0 Access) */",
        "static inline uint32_t taalas_mmio_rd32(uintptr_t bar0, uint32_t off) {",
        "    return *(volatile const uint32_t *)(bar0 + off);",
        "}",
        "static inline void taalas_mmio_wr32(uintptr_t bar0, uint32_t off, uint32_t val) {",
        "    *(volatile uint32_t *)(bar0 + off) = val;",
        "}",
        "static inline uint64_t taalas_read_perf_cycles(uintptr_t bar0) {",
        "    uint32_t lo = taalas_mmio_rd32(bar0, TAALAS_REG_PERF_CYCLES_LO);",
        "    uint32_t hi = taalas_mmio_rd32(bar0, TAALAS_REG_PERF_CYCLES_HI);",
        "    return ((uint64_t)hi << 32) | (uint64_t)lo;",
        "}",
        "",
        "#endif /* TAALAS_REGS_H */",
        "",
    ]
    out_h.write_text("\n".join(lines), encoding="utf-8")


if __name__ == "__main__":
    here = Path(__file__).resolve().parent
    generate(here / "taalas_csr_map.json", here / "taalas_regs.h")
    print("Generated sw/taalas_regs.h cleanly.")
