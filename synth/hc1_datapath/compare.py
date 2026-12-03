"""Compare deployed HC1 operator paths with identical mapping and STA constraints."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]


def run(args, work, log):
    with (work / log).open('w') as out:
        subprocess.run(args, cwd=work, stdout=out, stderr=subprocess.STDOUT, check=True)


def read_result(work, commit, lib):
    synthesis = (work / 'synth.log').read_text()
    timing = (work / 'sta.log').read_text()
    if re.search(r'^(Error:|Warning:)', timing, re.M):
        raise ValueError(f"Inspect diagnostics in {work / 'sta.log'}")
    area = float(re.findall(r"Chip area for module .*?:\s*([\d.]+)", synthesis)[-1])
    slack = float(re.findall(r'^worst slack(?: max)?\s+([-+\d.]+)', timing, re.M)[-1])
    tns = float(re.findall(r'^tns\s+([-+\d.]+)', timing, re.M)[-1])
    return dict(
        commit = commit,
        mapping = ("buffered" if (work / "drive.constr").exists() else
                 "direct" if (work / "map.abc").exists() else "default"),
        rtl_sha256 = hashlib.sha256((work / 'source.sv').read_bytes()).hexdigest(),
        wrapper_sha256 = hashlib.sha256((HERE / 'paths.sv').read_bytes()).hexdigest(),
        liberty_sha256 = hashlib.sha256(lib.read_bytes()).hexdigest(),
        cell_area_um2 = area,
        setup_slack_ns = slack,
        total_negative_slack_ns = tns,
        period_minus_slack_ns = round(1.333 - slack, 4),
    )


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--before', required=True)
    cli.add_argument('--after', required=True)
    cli.add_argument('--out', required=True, type=Path)
    cli.add_argument('--yosys', default='yosys')
    cli.add_argument('--sta', default='sta')
    cli.add_argument('--mapping', choices=('default', 'direct', 'buffered'), default='buffered',
                     help = 'buffered adds fanout buffering and gate sizing to the direct mapping')
    cli.add_argument('--operator', choices=('rope', 'flash'), help='limit both revisions to one operator')
    args = cli.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    lib = REPO / 'synth/lib/NangateOpenCellLibrary_typical.lib'
    results = {}
    for version, ref in [('before', args.before), ('after', args.after)]:
        commit = subprocess.check_output(['git', 'rev-parse', ref + '^{commit}'], cwd=REPO, text=True).strip()
        for path, rtl in [('rope', 'taalas_rope_cordic_unit'), ('flash', 'taalas_flash_decode_attention')]:
            if args.operator and args.operator != path:
                continue
            top = 'hc1_' + path + '_path'
            work = out / (version + '_' + path)
            work.mkdir()
            source = subprocess.check_output(['git', 'show', commit + ':rtl_v3/' + rtl + '.sv'], cwd=REPO)
            (work / 'source.sv').write_bytes(source)
            script = ''
            if args.mapping in ('direct', 'buffered'):
                commands = 'strash; dc2; strash; &get -n; &nf -D 1333; &put'
                script = '-script map.abc '
                if args.mapping  ==  'buffered':
                    (work / 'drive.constr').write_text('set_driving_cell BUF_X1\nset_load 5.0\n')
                    commands += '; buffer -p -N 10; upsize -D 1333; dnsize -D 1333'
                    script += '-constr drive.constr '
                (work / 'map.abc').write_text(commands + '\n')
            (work / 'synth.ys').write_text(f"""read_slang --top {top} --ignore-assertions source.sv {HERE/'paths.sv'}
synth -top {top} -flatten -noabc
dfflibmap -liberty {lib}
abc {script}-D 1333 -liberty {lib}
clean
stat -liberty {lib}
write_verilog -noattr -noexpr -nohex -simple-lhs mapped.v
""")
            run([args.yosys, '-m', 'slang', '-s', 'synth.ys'], work, 'synth.log')
            inputs = 'valid_i ntk_scale_en_i position* vector_i*' if path == 'rope' else 'start_seq_i kv_valid_i kv_last_i q* k_byte* v_byte*'
            (work / 'sta.tcl').write_text(f"""read_liberty {lib}
read_verilog mapped.v
link_design {top}
create_clock -name core -period 1.333 [get_ports clk]
set inputs [get_ports {{{inputs}}}]
set_input_delay 0.1 -clock core $inputs
set_input_delay 0.1 -clock core [get_ports rst_n]
set_driving_cell -lib_cell BUF_X1 $inputs
set_false_path -from [get_ports rst_n]
set_output_delay 0.1 -clock core [all_outputs]
set_load 5 [all_outputs]
check_setup
report_checks -path_delay max -digits 4
report_worst_slack -digits 4
report_tns -digits 4
exit
""")
            run([args.sta, '-no_init', '-exit', 'sta.tcl'], work, 'sta.log')
            results[work.name] = read_result(work, commit, lib)
            (out / 'compare.json').write_text(json.dumps(results, indent=2) + '\n')
            print(work.name, results[work.name], flush=True)


if __name__ == '__main__':
    main()
