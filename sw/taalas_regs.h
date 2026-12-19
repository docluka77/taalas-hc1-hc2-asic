/* AUTO-GENERATED FROM sw/taalas_csr_map.json — DO NOT EDIT BY HAND */
#ifndef TAALAS_REGS_H
#define TAALAS_REGS_H

#include <stdint.h>

#define TAALAS_CHIP_ID_EXPECTED    0x54412601U
#define TAALAS_JTAG_IDCODE_VAL     0x154A154BU

/* AXI4-Lite CSR Byte Offsets */
#define TAALAS_REG_CHIP_ID          (0x0000U)  /* RO  : Silicon chip identifier */
#define TAALAS_REG_BUILD_CAPS       (0x0004U)  /* RO  : [31:24]=HEAD_BITS, [23:16]=MAC_ROWS, [15]=RADIX4, [14]=DMA_ECC, [13]=MBIST, [12]=JTAG, [11]=CDC, [10]=WDT, [9]=KV_ECC, [8]=ICG, [7]=DVFS_PVT */
#define TAALAS_REG_CTRL             (0x0008U)  /* RW  : [0]=core_en, [1]=soft_rst(W1P), [2]=wdt_en, [3]=ecc_en, [4]=crc_rst(W1P), [5]=irq_en, [6]=logit_cap_en */
#define TAALAS_REG_STATUS           (0x000CU)  /* RO  : [0]=busy, [1]=err, [2]=dma_full, [3]=dma_empty, [4]=mbist_run, [5]=mbist_done, [6]=mbist_pass, [7]=wdt_exp, [8]=ecc_sec, [9]=ecc_ded, [10]=tok_empty, [11]=tok_full, [12]=logit_empty, [13]=dvfs_warn, [14]=dvfs_trip */
#define TAALAS_REG_IRQ_ENABLE       (0x0010U)  /* RW  : [0]=inf_done, [1]=ecc_sec, [2]=ecc_ded, [3]=wdt_timeout, [4]=mbist_done, [5]=core_err_kv_ded, [6]=thermal_warn_trip */
#define TAALAS_REG_IRQ_STATUS       (0x0014U)  /* W1C : Write-1-to-clear latched interrupt status matching IRQ_ENABLE */
#define TAALAS_REG_CMD_CFG          (0x0018U)  /* RW  : [9:0]=prompt_len, [19:10]=answer_len, [20]=stop_eos, [29:21]=eos_id, [31]=launch(W1P) */
#define TAALAS_REG_TOKEN_IN         (0x001CU)  /* WO  : [19:0]=input token ID pushed into Token-In Async CDC FIFO */
#define TAALAS_REG_TOKEN_OUT        (0x0020U)  /* RO  : Pop-on-read: [8:0]=token, [17:9]=pos, [18]=answer, [19]=last, [31]=valid */
#define TAALAS_REG_DMA_CFG_CTRL     (0x0024U)  /* RW  : [2:0]=space, [18:3]=addr, [31]=auto_inc */
#define TAALAS_REG_DMA_WDATA0       (0x0028U)  /* RW  : 128-bit weight staging word [31:0] */
#define TAALAS_REG_DMA_WDATA1       (0x002CU)  /* RW  : 128-bit weight staging word [63:32] */
#define TAALAS_REG_DMA_WDATA2       (0x0030U)  /* RW  : 128-bit weight staging word [95:64] */
#define TAALAS_REG_DMA_WDATA3       (0x0034U)  /* WO  : 128-bit weight staging word [127:96] + commits SECDED DMA push */
#define TAALAS_REG_WEIGHT_CRC32     (0x0038U)  /* RO  : Hardware IEEE 802.3 CRC-32 over all accepted clean weight words */
#define TAALAS_REG_WEIGHT_WORDS     (0x003CU)  /* RO  : Total clean 128-bit weight words committed to on-chip SRAM */
#define TAALAS_REG_MBIST_CTRL       (0x0040U)  /* RW  : [0]=start(W1P), [1]=checkerboard, [15:4]=max_addr */
#define TAALAS_REG_MBIST_STATUS     (0x0044U)  /* RO  : [31]=done, [30]=pass, [29]=fail, [28]=running, [27:25]=stage, [24:21]=bank, [20:9]=addr, [8:0]=fail_cnt */
#define TAALAS_REG_MBIST_FAILDATA   (0x0048U)  /* RO  : [31:16]=expected, [15:0]=observed */
#define TAALAS_REG_ECC_CTRL         (0x004CU)  /* RW  : [0]=inj_sec(W1P), [1]=inj_ded(W1P), [7:2]=bit0, [13:8]=bit1 */
#define TAALAS_REG_ECC_COUNTS       (0x0050U)  /* RO  : [15:0]=sec_cnt, [31:16]=ded_cnt */
#define TAALAS_REG_ECC_FAULT_LOG    (0x0054U)  /* RO  : [15:0]=addr, [18:16]=space, [31:24]=syndrome */
#define TAALAS_REG_WDT_LOAD         (0x0058U)  /* RW  : Watchdog timeout threshold in core_clk cycles (0=disabled) */
#define TAALAS_REG_WDT_STATUS       (0x005CU)  /* RO  : [15:0]=counter_lo, [31:16]=auto_reset_cnt */
#define TAALAS_REG_PERF_CYCLES_LO   (0x0060U)  /* RO  : 64-bit core cycle counter [31:0]; reading atomically latches HI */
#define TAALAS_REG_PERF_CYCLES_HI   (0x0064U)  /* RO  : Atomic snapshot of core cycle counter [63:32] */
#define TAALAS_REG_PERF_TOKENS      (0x0068U)  /* RO  : Total output tokens retired */
#define TAALAS_REG_PERF_LOGITS      (0x006CU)  /* RO  : Total vocabulary logits emitted */
#define TAALAS_REG_SCRATCHPAD       (0x0070U)  /* RW  : General-purpose 32-bit host/bring-up scratchpad */
#define TAALAS_REG_LOGIT_DATA       (0x0074U)  /* RO  : Pop-on-read Q16.16 signed logit from Logit Async CDC FIFO */
#define TAALAS_REG_LOGIT_META       (0x0078U)  /* RO  : [8:0]=vocab_id, [31]=valid */
#define TAALAS_REG_DVFS_CTRL        (0x007CU)  /* RW  : [0]=dvfs_en, [1]=sample_trig(W1P), [15:4]=dro_cnt, [21:16]=active_tiles, [25:22]=c2c_act */
#define TAALAS_REG_DVFS_STATUS      (0x0080U)  /* RO  : [1:0]=active_pstate, [3:2]=target_pstate, [4]=warn, [5]=trip, [6]=busy, [7]=dfs_clk_en, [19:8]=vdd_mv, [31:20]=switch_cnt */
#define TAALAS_REG_DVFS_THERMAL     (0x0084U)  /* RO  : [15:0]=junction_temp_c_q8_8, [31:16]=est_power_w_q8_8 */
#define TAALAS_REG_SOC_POWER_STAT   (0x0088U)  /* RO  : [15:0]=icg_gated_cycles, [31:16]=dvfs_throttle_cycles */

/* CTRL (0x0008) Bit Masks */
#define TAALAS_CTRL_CORE_EN        (1U << 0)
#define TAALAS_CTRL_SOFT_RST       (1U << 1)
#define TAALAS_CTRL_WDT_EN         (1U << 2)
#define TAALAS_CTRL_ECC_EN         (1U << 3)
#define TAALAS_CTRL_CRC_RST        (1U << 4)
#define TAALAS_CTRL_IRQ_EN         (1U << 5)
#define TAALAS_CTRL_LOGIT_CAP_EN   (1U << 6)

/* IRQ_ENABLE / IRQ_STATUS (0x0010 / 0x0014) Bit Masks */
#define TAALAS_IRQ_INF_DONE        (1U << 0)
#define TAALAS_IRQ_ECC_SEC         (1U << 1)
#define TAALAS_IRQ_ECC_DED         (1U << 2)
#define TAALAS_IRQ_WDT_TIMEOUT     (1U << 3)
#define TAALAS_IRQ_MBIST_DONE      (1U << 4)
#define TAALAS_IRQ_CORE_ERR_KV_DED (1U << 5)
#define TAALAS_IRQ_THERMAL_EVENT   (1U << 6)
#define TAALAS_IRQ_ALL             (0x7FU)

/* Inline MMIO Helpers (Volatile 32-bit BAR0 Access) */
static inline uint32_t taalas_mmio_rd32(uintptr_t bar0, uint32_t off) {
    return *(volatile const uint32_t *)(bar0 + off);
}
static inline void taalas_mmio_wr32(uintptr_t bar0, uint32_t off, uint32_t val) {
    *(volatile uint32_t *)(bar0 + off) = val;
}
static inline uint64_t taalas_read_perf_cycles(uintptr_t bar0) {
    uint32_t lo = taalas_mmio_rd32(bar0, TAALAS_REG_PERF_CYCLES_LO);
    uint32_t hi = taalas_mmio_rd32(bar0, TAALAS_REG_PERF_CYCLES_HI);
    return ((uint64_t)hi << 32) | (uint64_t)lo;
}

#endif /* TAALAS_REGS_H */
