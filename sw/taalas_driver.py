#!/usr/bin/env python3
"""
Taalas Commercial Host Driver HAL (sw/taalas_driver.py)
Provides a transport-agnostic silicon bring-up and inference driver over
AXI4-Lite CSRs + AXI4-Stream 128-bit Weight DMA (matching sw/taalas_csr_map.json).
Supports live PCIe/MMIO backends as well as VCS Hardware-in-the-Loop (HIL) scripts.
"""
from __future__ import annotations

import json
import struct
import zlib
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, List, Optional, Tuple


class CSRTransport:
    """Abstract MMIO / AXI4-Lite + AXI4-Stream transport interface."""

    def read32(self, offset: int) -> int:
        raise NotImplementedError

    def write32(self, offset: int, value: int, wstrb: int = 0xF) -> None:
        raise NotImplementedError

    def stream_dma_word(self, space: int, addr: int, word128: int) -> None:
        raise NotImplementedError


class ScriptedHILTransport(CSRTransport):
    """Records deterministic silicon bring-up commands and checks hardware receipts."""

    def __init__(self) -> None:
        self.trace: List[Dict[str, object]] = []
        self._mock_regs: Dict[int, int] = {}

    def read32(self, offset: int) -> int:
        self.trace.append({"op": "RD32", "offset": f"0x{offset:04x}"})
        return self._mock_regs.get(offset, 0)

    def write32(self, offset: int, value: int, wstrb: int = 0xF) -> None:
        self.trace.append({"op": "WR32", "offset": f"0x{offset:04x}", "val": f"0x{value:08x}", "wstrb": wstrb})
        self._mock_regs[offset] = value & 0xFFFFFFFF

    def stream_dma_word(self, space: int, addr: int, word128: int) -> None:
        self.trace.append({"op": "DMA128", "space": space, "addr": addr, "data": f"{word128:032x}"})


@dataclass
class BuildCaps:
    head_bits: int
    mac_rows: int
    sqrt_radix4: bool
    dma_ecc: bool
    mbist: bool
    jtag: bool
    cdc: bool
    wdt: bool
    kv_ecc: bool
    icg: bool
    dvfs_pvt: bool


class TaalasHostDriver:
    """Production host bring-up & inference driver for taalas_stories260k_soc_top."""

    def __init__(self, transport: CSRTransport, csr_map_path: Optional[Path] = None) -> None:
        self.tr = transport
        map_path = csr_map_path or (Path(__file__).resolve().parent / "taalas_csr_map.json")
        spec = json.loads(map_path.read_text(encoding="utf-8"))
        self.expected_chip_id = int(spec["chip_id"], 16)
        self.reg: Dict[str, int] = {r["name"]: int(r["offset"], 16) for r in spec["registers"]}

    def probe(self) -> Tuple[int, BuildCaps]:
        chip_id = self.tr.read32(self.reg["CHIP_ID"])
        caps_raw = self.tr.read32(self.reg["BUILD_CAPS"])
        caps = BuildCaps(
            head_bits=(caps_raw >> 24) & 0xFF,
            mac_rows=(caps_raw >> 16) & 0xFF,
            sqrt_radix4=bool((caps_raw >> 15) & 1),
            dma_ecc=bool((caps_raw >> 14) & 1),
            mbist=bool((caps_raw >> 13) & 1),
            jtag=bool((caps_raw >> 12) & 1),
            cdc=bool((caps_raw >> 11) & 1),
            wdt=bool((caps_raw >> 10) & 1),
            kv_ecc=bool((caps_raw >> 9) & 1),
            icg=bool((caps_raw >> 8) & 1),
            dvfs_pvt=bool((caps_raw >> 7) & 1),
        )
        return chip_id, caps

    def init_silicon(self, wdt_cycles: int = 100_000, enable_irqs: int = 0x7F) -> None:
        self.tr.write32(self.reg["IRQ_ENABLE"], enable_irqs & 0x7F)
        self.tr.write32(self.reg["WDT_LOAD"], wdt_cycles)
        self.tr.write32(self.reg["CTRL"], 0x0000_002D)  # core_en | wdt_en | ecc_en | irq_en

    def run_mbist(self, max_addr: int = 4095, checkerboard: bool = True) -> int:
        val = ((max_addr & 0xFFF) << 4) | ((1 if checkerboard else 0) << 1) | 1
        self.tr.write32(self.reg["MBIST_CTRL"], val)
        return self.tr.read32(self.reg["MBIST_STATUS"])

    def load_weight_image(self, words: List[Tuple[int, int, int]]) -> int:
        """Stream (space, addr, 128b_word) list and return expected IEEE 802.3 CRC-32."""
        self.tr.write32(self.reg["CTRL"], 0x0000_003D)  # pulse crc_rst
        crc = 0
        for sp, addr, w128 in words:
            self.tr.stream_dma_word(sp, addr, w128)
            crc = zlib.crc32(w128.to_bytes(16, "little"), crc)
        return crc & 0xFFFFFFFF

    def submit_inference(
        self, prompt_tokens: List[int], answer_len: int, stop_eos: bool = True, eos_id: int = 2
    ) -> None:
        cmd = (
            (1 << 31)
            | ((eos_id & 0x1FF) << 21)
            | ((1 if stop_eos else 0) << 20)
            | ((answer_len & 0x3FF) << 10)
            | (len(prompt_tokens) & 0x3FF)
        )
        self.tr.write32(self.reg["CMD_CFG"], cmd)
        for tok in prompt_tokens:
            self.tr.write32(self.reg["TOKEN_IN"], tok & 0xFFFFF)

    def read_dvfs_telemetry(self) -> Dict[str, float]:
        st = self.tr.read32(self.reg["DVFS_STATUS"])
        th = self.tr.read32(self.reg["DVFS_THERMAL"])
        ps = self.tr.read32(self.reg["SOC_POWER_STAT"])
        return {
            "active_pstate": st & 0x3,
            "target_pstate": (st >> 2) & 0x3,
            "thermal_warn": bool((st >> 4) & 1),
            "thermal_trip": bool((st >> 5) & 1),
            "vdd_mv": (st >> 8) & 0xFFF,
            "temp_c": (th & 0xFFFF) / 256.0,
            "est_power_w": ((th >> 16) & 0xFFFF) / 256.0,
            "icg_gated_cycles": ps & 0xFFFF,
            "dvfs_throttle_cycles": (ps >> 16) & 0xFFFF,
        }


def pack_dma_binary(image_txt: Path, out_bin: Path) -> Dict[str, object]:
    """Pack text image (space addr hex128) into binary DMA image with header & IEEE CRC-32."""
    records = []
    crc = 0
    with image_txt.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.split()
            if len(parts) != 3:
                continue
            sp, addr, hx = int(parts[0]), int(parts[1]), int(parts[2], 16)
            raw16 = hx.to_bytes(16, "little")
            crc = zlib.crc32(raw16, crc)
            records.append(struct.pack("<BHI16s", sp, addr, 0, raw16))
    crc &= 0xFFFFFFFF
    header = struct.pack("<4sIII", b"TALA", 1, len(records), crc)
    out_bin.write_bytes(header + b"".join(records))
    return {"magic": "TALA", "version": 1, "words": len(records), "ieee_crc32": f"0x{crc:08x}"}
