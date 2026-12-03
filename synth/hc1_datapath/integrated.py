"""Synthesize reticle or HC1 logic with the behavioral arrays as macro ports.

Only SRAM and masked ROM are cut. Keeping the compute units exposes the
complete standard-cell datapath cost. The memory ports remain visible in
the netlist for binding to characterized macros.
"""
import argparse
import pathlib
import re

from compare import HERE, REPO, run


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out',type=pathlib.Path,required=True)
    parser.add_argument('--yosys',default='yosys')
    parser.add_argument('--memory-netlist',action='store_true',
                        help='keep inferred memory blocks in an integrated RTLIL netlist')
    parser.add_argument('--reticle',action='store_true')
    parser.add_argument('--layers',type=int)
    parser.add_argument("--context-depth",type=int,default=1024)
    parser.add_argument('--users',type=int,default=8,choices=(8,16,32,64))
    args = parser.parse_args()
    work = args.out.resolve()
    work.mkdir(parents=True,exist_ok=False)
    top = 'taalas_hc1_32layer_reticle_top' if args.reticle else 'taalas_hc1_chip_top'
    cut = {'taalas_via_mask_rom_macro'}
    if not args.memory_netlist:
        cut.add('taalas_kv_sram_bank')
    files = (REPO/'uvm_tb/vcs/reticle_interleaved/sources.f').read_text().splitlines()
    text = []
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
    lib=REPO/'synth/lib/NangateOpenCellLibrary_typical.lib'
    layers=args.layers if args.layers is not None else (32 if args.reticle else 4)
    params=f'-GNUM_LAYERS_PARAM={layers} -GKV_CONTEXT_DEPTH={args.context_depth}'
    if args.reticle:
        params+=f' -GNUM_USERS={args.users}'
    elif args.users!=8:
        parser.error('only the reticle top supports more than eight users')
    (work/'drive.constr').write_text('set_driving_cell BUF_X1\nset_load 5\n')
    (work/'map.abc').write_text('strash; dc2; strash; &get -n; &nf -D 1333; &put; '
                                'buffer -p -N 10; upsize -D 1333; dnsize -D 1333\n')
    hierarchy='--keep-hierarchy' if args.memory_netlist else ''
    script=f"""read_slang --top {top} {params} {hierarchy} --ignore-assertions source.sv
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
        script+=f"""flatten
expose -evert -sep __ {top}/t:*taalas_via_mask_rom_macro* {top}/t:*taalas_kv_sram_bank*
hierarchy -check -top {top}
synth -top {top} -flatten -noabc
dfflibmap -liberty {lib}
abc -script map.abc -constr drive.constr -D 1333 -liberty {lib}
clean
stat -liberty {lib}
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
"""
    (work/'synth.ys').write_text(script)
    run([args.yosys,'-m','slang','-s','synth.ys'],work,'synth.log')


if __name__=='__main__':
    main()
