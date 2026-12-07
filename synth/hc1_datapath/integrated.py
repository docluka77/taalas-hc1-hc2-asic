"""Map the real HC1 or reticle compute logic and its shared interfaces.

The default flow exposes SRAM and masked ROM ports. The SG13G2 flow
retains characterized KV hard macros with masked ROM as a boundary.
"""
import argparse
import pathlib
import re

from compare import REPO, run
from kv_ingress_path import SG13_DATA, SG13_ECC, SG13_STDCELL, SG13_TIES, ihp_sram_pins


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=pathlib.Path,required=True)
    parser.add_argument('--yosys',default='yosys')
    parser.add_argument('--memory-netlist',action='store_true',
                        help='keep inferred memory blocks in an integrated RTLIL netlist')
    parser.add_argument('--reticle',action='store_true')
    parser.add_argument('--legacy-embed8', action='store_true', help='reproduce the historical 256-row ROM geometry')
    parser.add_argument('--layers',type=int)
    parser.add_argument("--context-depth",type=int,default=1024)
    parser.add_argument('--c2c-partition', action='store_true',
                        help='map an eight-layer partition with tagged C2C ingress and egress')
    parser.add_argument('--layer-base', type=int, default=0,
                        help='first global NoC layer address for a C2C partition')
    parser.add_argument('--users',type=int,default=8,choices=(8,16,32,64))
    parser.add_argument('--sg13-views', type=pathlib.Path,
                        help='bind the IHP SRAM macros and use matching SG13G2 standard cells')
    parser.add_argument('--period-ns', type=float, help='ABC timing target')
    parser.add_argument('--kv-pipeline', action='store_true', help='enable the registered ECC response')
    args = parser.parse_args()
    if args.c2c_partition:
        if not args.reticle or args.layers not in (None, 8) or not 0 <= args.layer_base <= 24:
            parser.error('a C2C partition requires --reticle, eight layers and a base of 0..24')
        args.layers = 8
    elif args.layer_base:
        parser.error('--layer-base requires --c2c-partition')
    period = args.period_ns if args.period_ns is not None else (20 if args.sg13_views else 1.333)
    if period <= 0:
        parser.error('clock period must be positive')
    work = args.out.resolve()
    work.mkdir(parents=True,exist_ok=False)
    top = 'taalas_hc1_32layer_reticle_top' if args.reticle else 'taalas_hc1_chip_top'
    cut = {'taalas_via_mask_rom_macro'}
    if not args.memory_netlist and not args.sg13_views:
        cut.add('taalas_kv_sram_bank')
    files = (REPO/'uvm_tb/vcs/reticle_interleaved/sources.f').read_text().splitlines()
    text = []
    lib = REPO/'synth/lib/NangateOpenCellLibrary_typical.lib'
    driver = 'BUF_X1'
    ties = ''
    define = ''
    if args.sg13_views:
        views = args.sg13_views.resolve(strict=True)
        lib = views/SG13_STDCELL
        driver = 'sg13g2_buf_2'
        hi, hi_pin, lo, lo_pin = SG13_TIES
        ties = f"hilomap -hicell {hi} {hi_pin} -locell {lo} {lo_pin}\n"
        define = '-DTAALAS_KV_SG13G2'
        text += [ihp_sram_pins(views/f"{name}.v") for name in (SG13_DATA, SG13_ECC)]
        text.append((REPO/'rtl_v3/taalas_kv_sram_bank_sg13g2.sv').read_text())
    cut_found = set()
    for name in files:
        path = REPO/name
        if not name.startswith('rtl_v3/') or path.stem.endswith('_top') and path.stem != top:
            continue
        source = path.read_text()
        for module in cut:
            source, count = re.subn(rf"^(module\s+{module}\b.*?^\s*\);).*?^endmodule\b",
                                    r"(* blackbox *) \1\nendmodule", source, flags=re.M | re.S)
            if count:
                cut_found.add(module)
        text.append(source)
    if cut_found != cut:
        raise ValueError(f"missing SRAM/ROM module headers: {sorted(cut - cut_found)}")
    (work/'source.sv').write_text('\n'.join(text))
    layers=args.layers if args.layers is not None else (32 if args.reticle else 4)
    params=f'-GNUM_LAYERS_PARAM={layers} -GKV_CONTEXT_DEPTH={args.context_depth}'
    if args.legacy_embed8:
        params += ' -GLEGACY_EMBED8=1'
    if args.c2c_partition:
        params += f' -GC2C_PARTITION=1 -GLAYER_BASE={args.layer_base}'
    if args.kv_pipeline or args.sg13_views:
        params += ' -GKV_ECC_PIPELINE=1'
    if args.reticle:
        params+=f' -GNUM_USERS={args.users}'
    elif args.users!=8:
        parser.error('only the reticle top supports more than eight users')
    target_ps = period*1000
    (work/'drive.constr').write_text(f'set_driving_cell {driver}\nset_load 5\n')
    (work/'map.abc').write_text(f'strash; dc2; strash; &get -n; &nf -D {target_ps:g}; &put; '
                               f'buffer -p -N 10; upsize -D {target_ps:g}; dnsize -D {target_ps:g}\n')
    hierarchy = '--keep-hierarchy' if args.memory_netlist else ''
    script=f"""read_slang --top {top} {params} {hierarchy} {define} --ignore-assertions source.sv
hierarchy -check -top {top}
proc
"""
    if args.memory_netlist:
        script+="""opt -fast
memory -nomap
check -assert
stat
write_rtlil integrated.il
"""
    else:
        exposed = f"{top}/t:*taalas_via_mask_rom_macro*"
        if not args.sg13_views:
            exposed += f" {top}/t:*taalas_kv_sram_bank*"
        script+=f"""flatten
expose -evert -sep __ {exposed}
hierarchy -check -top {top}
synth -top {top} -flatten -noabc
dfflibmap -liberty "{lib}"
abc -script map.abc -constr drive.constr -D {target_ps:g} -liberty "{lib}"
{ties}clean
stat -liberty "{lib}"
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
"""
    (work/'synth.ys').write_text(script)
    run([args.yosys,'-m','slang','-s','synth.ys'],work,'synth.log')


if __name__=='__main__':
    main()
