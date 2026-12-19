# Taalas Commercial Host Software Stack (`sw/`)

Single-source-of-truth CSR definition, C HAL header generator, Python host bring-up driver, and Hardware-in-the-Loop (HIL) runner for [`rtl_v3/taalas_stories260k_soc_top.sv`](../rtl_v3/taalas_stories260k_soc_top.sv).

## Components

| File | Role |
|---|---|
| [`taalas_csr_map.json`](taalas_csr_map.json) | Canonical 35-register AXI4-Lite CSR specification (`0x0000`–`0x0088`) |
| [`gen_regs_h.py`](gen_regs_h.py) | Code generator emitting `taalas_regs.h` from `taalas_csr_map.json` |
| [`taalas_regs.h`](taalas_regs.h) | Auto-generated C99/C11 MMIO HAL header (BAR0 read/write + tear-free 64-bit cycle counter) |
| [`taalas_driver.py`](taalas_driver.py) | Transport-agnostic Python host driver (`probe`, `init_silicon`, `run_mbist`, `load_weight_image`, `submit_inference`, `read_dvfs_telemetry`, binary `TALA` DMA image packer with IEEE 802.3 CRC-32) |
| [`run_hil_bringup.py`](run_hil_bringup.py) | Cross-checks `taalas_csr_map.json === taalas_regs.h === taalas_stories260k_soc_top.sv` (`0` drift) and executes full HIL bring-up against VCS `simv_soc` |

## Quick Usage

```bash
# 1. Regenerate C HAL header and verify 100% CSR map parity with RTL
python3 sw/gen_regs_h.py
python3 sw/run_hil_bringup.py

# 2. Execute full Hardware-in-the-Loop bring-up against compiled VCS SoC binary
python3 sw/run_hil_bringup.py --simv /path/to/simv_soc --model-hex /path/to/image.txt --ref-tok /path/to/ref_tokens.txt
```
