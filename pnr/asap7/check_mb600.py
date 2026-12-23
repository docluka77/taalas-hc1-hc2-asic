"""Fail closed on incomplete MBIST 600 ps evidence. Run with Python 3.8+."""
import contextlib
import json
import os
import re
import sys
import tempfile
from collections import Counter
from pathlib import Path

from mb600_sdf import adapt
from post_activity import convert
from post_evidence import audit_openroad, audit_gls, audit_fm, match
from run_stages import digest, metrics_for, require

FLOW = Path(__file__).resolve().parent
TOP = 'taalas_sram_mbist_ctrl'
CORNERS = ['ss', 'tt', 'ff']


def paths(work, kind):
    groups = {}
    for section in (work / (kind+'.rpt')).read_text().split('Startpoint: ')[1:]:
        start = section.split()[0]
        end = match(r'^Endpoint: (\S+)', section)
        group = match(r'^Path Group: (\S+)', section)
        slack = float(match(r'^\s*(-?[\d.]+)\s+slack \((?:MET|VIOLATED)\)', section))
        if group not in groups or groups[group]['slack_ps'] > slack:
            groups[group] = dict(start=start, end=end, slack_ps=slack)
        if group == 'asynchronous':
            check = 'removal' if kind == 'min' else 'recovery'
            endpoint = match(r'^Endpoint: (.+)$', section)
            require(start == 'rst_n_i' and '('+check+' check against rising-edge clock clk_i)' in endpoint,
                    'Unexpected asynchronous path')
    require(set(groups) == {'clk_i', 'asynchronous'}, 'Incomplete groups')
    return groups


def annotation(work, fine, mapping):
    a = audit_gls(work, 'mbist', int((work/'status').read_text()))
    warnings = set(a['compile_warnings'])
    require(a['runtime_clean'] and not warnings - (set() if fine else {'DRTZ'}), 'GLS '+work.name)
    run = (work/'run.log').read_text()
    require(run.count('MBIST_CASE ') == 3 and 'injected=1 stage=1' in run, 'Incomplete fault test')
    require('Warning-' not in run and 'MISSING_RESET_CHECK' not in run, 'Runtime warning')
    ann = (work/'sdfAnnotateInfo').read_text().split('# Static entries in elaborated design:')[0]
    entries = a['annotation']
    for tag in ('INTERCONNECT(MIPD)', 'INTERCONNECT(MSID)', 'SETUPHOLD', 'RECREM', 'WIDTH', 'Negative Tchecks'):
        entries[tag] = int(match(r'^#\s+' + re.escape(tag) + r'\s+=\s+(\d+)', ann))
    require(entries['INTERCONNECT(MIPD)'] + entries['INTERCONNECT(MSID)'] ==
            entries['INTERCONNECT'] == mapping['interconnect'], 'Dropped interconnect')
    require(entries['IOPATH'] == entries['IOPATH Delays'] == mapping['iopath'], 'Dropped IOPATH')
    for tag in ('SETUPHOLD', 'RECREM', 'WIDTH'):
        require(entries[tag] == mapping[tag.lower()] == 4 * mapping['flops'], 'Lost '+tag)
    require(entries['TIMINGCHECK(ALL)'] == 12 * mapping['flops'] and
            entries['Timing Checks'] == 30 * mapping['flops'] and entries['Negative Tchecks'] > 0,
            'Timing checks')
    a['precision_fs'] = 1 if fine else 100
    a['annotation_sha256'] = digest(work/'sdfAnnotateInfo')
    return a


def probe(work, removal):
    log = (work/'probe.log').read_text()
    require('Doing SDF annotation' in log and 'PROBE_RESET_BEGIN' in log and
            'RECOVERY_REMOVAL_EVENT' in log and 'Timing violation' in log and
            'MISSING_RESET_CHECK' not in log and 'MBIST_POST_PASS' not in log, 'Missing negative control')
    for values in re.findall(r'\$recrem\( posedge (?:SETN|RESETN):(\d+), posedge CLK:(\d+), limits: \( *(-?\d+), *(-?\d+)\)', log):
        rst, clk, rec, rem = map(int, values)
        delta, limit = (rst-clk, rem) if removal else (clk-rst, rec)
        if 0 < delta < limit:
            return dict(reset_minus_clk_ps=(rst-clk)/10, limit_ps=limit/10,
                        expected_failure_observed=True, log_sha256=digest(work/'probe.log'))
    raise ValueError('Wrong side of clock '+str(work))


def replay_sdf(sdf, net, lib, gls, fine, corner, tmp):
    text = sdf.read_text()
    cwd = Path.cwd()
    try:
        os.chdir(tmp)
        adapt(text, net, lib)
    finally:
        os.chdir(cwd)
    for name in ('vcs.sdf', 'timing.v', 'dut.v', 'mapping.json'):
        require(digest(tmp/name) == digest(gls/name), 'Different generated timing view '+name)
    for source, target in [(gls/'timing.v', fine/'timing.v'), (FLOW/'tb_mbist_post.sv', fine/'tb.sv')]:
        require(source.read_text().replace('1ns/100fs', '1ns/1fs') == target.read_text(), 'Precision replay drift')
    mapping = json.loads((gls/'mapping.json').read_text())
    mapping['iopath'] = text.count('(IOPATH ')
    mapping['vcs_sdf_sha256'] = digest(gls/'vcs.sdf')
    idx = 0 if corner == 'ff' else 2
    vals = [float(x.split(':')[idx]) for row in text.splitlines()
            if '(INTERCONNECT ' in row or '(IOPATH ' in row
            for x in re.findall(r'\(([-+\d.]*:[-+\d.]*:[-+\d.]*)\)',row)]
    mapping['selected_nonzero_delay_fields_below_50fs'] = sum(0 < abs(v) < 0.05 for v in vals)
    mapping['minimum_nonzero_abs_ps'] = min(abs(v) for v in vals if v)
    return mapping


def collect(build, route, post, tmp):
    metrics, route_hashes = metrics_for(route, 'mbist', 'drt')
    net = (route/'routed.v').read_text()
    read = lambda name: (build/name).read_text()
    rtl = FLOW.parents[1]/'rtl_v3'/(TOP+'.sv')
    require(read('candidate.sv') == rtl.read_text().split('    typedef enum')[0] +
            (FLOW/'mb600_core.svh').read_text(), 'Mismatched source')
    proof = read('proof.log')
    require('Induction step proven: SUCCESS!' in proof and 'Imported 389 cells' in proof,
            'Missing or empty induction proof')
    depth = int(re.findall(r'\[induction step (\d+)\] Solving', proof)[-1])
    fm = audit_fm(post/'fm_merge', 'mbist', mbist_points=247)
    row = match(r'^Passing \(equivalent\)\s+([0-9 ]+)$', (post/'fm_merge/fm.log').read_text())
    require(list(map(int,row.split())) == [0,0,0,0,115,132,0,247], 'Formality partition')
    fm.update(ports=115, flops=132, automatic_duplicate_register_merging=True, black_boxes=0)
    result = dict(top=TOP, process='ASAP7 predictive RVT', period_ps=600, input_output_delay_ps=90,
                  early_late=[0.95,1.05], setup_hold_uncertainty_ps=[35,15], geometry=[4,12,16],
                  drt=metrics, drt_sha256=route_hashes,
                  reference_sha256=digest(rtl), build_sha256={n:digest(build/n) for n in
                  ('candidate.sv','mapped.v','proof.log','relation.sv','prove.ys')},
                  induction=dict(depth=depth, reset_low_at_step=1, passed=True, scope='sampled cycle equivalence'),
                  formality=fm, sta={}, simulation={})
    def audit(step, corner, directory=None):
        work = post/(directory or step)
        require((work/'status').read_text().strip() == '0', 'Bad exit '+step)
        return audit_openroad(work,'mbist',step,corner)
    result['rcx'] = audit('rcx','tt')
    dead = set(re.findall(r'(?m)^ \w+ (clkload\d+) \(\.A\([^)]+\)\);', net))
    lib = (Path(os.environ['ASAP7'])/'verilog/asap7_rvt_vcs_timing.v').read_text()
    for c in CORNERS:
        step = 'sta_'+c
        data = audit(step,c)
        work = post/step
        missing = {s.strip() for s in (work/'annotation.rpt').read_text().splitlines()
                   if s.strip() and not s.startswith('Found ')}
        require(missing == {d+'/Y' for d in dead} and data['unannotated'] == len(dead)
                and not data['partially_unannotated'], 'Unannotated connected node')
        data['unannotated_open_cts_outputs'] = len(dead)
        require(data['timing_met'] and data['setup_tns_ps'] == 0, 'Negative slack')
        for kind, key in [('max','setup_ps'),('min','hold_ps')]:
            groups = paths(work,kind)
            require(min(x['slack_ps'] for x in groups.values()) == data[key], 'Group mismatch')
            data[kind] = groups
        result['sta'][c] = data
        gls, fine = post/('gls_'+c), post/('fine_'+c)
        mapping = replay_sdf(work/'routed.sdf', net, lib, gls, fine, c, tmp)
        require(mapping['flops'] == 132, 'Unexpected flop count')
        result['simulation'][c] = dict(selection='min' if c == 'ff' else 'max', mapping=mapping,
            requested=annotation(gls,False,mapping), precision_replay=annotation(fine,True,mapping))
    result['tt_negative_controls'] = dict(recovery=probe(post/'gls_tt',False), removal=probe(post/'probe_tt',True))
    vcd = post/'gls_tt/active.vcd'
    with contextlib.redirect_stdout(sys.stderr):
        activity = convert(vcd,tmp,'mbist')
    for name in ('activity.tsv','activity.json','unknown.json'):
        require(digest(tmp/name) == digest(post/'activity'/name), 'VCD replay drift')
    unused = json.loads((tmp/'unknown.json').read_text())
    require(all(k not in net and v == activity['end'] - activity['start'] for k,v in unused.items()),
            'Unknown on a connected bit')
    require(activity['cycles'] == 2167 and activity['clock_edges'] == 4334, 'Wrong window')
    activity.update(vcd_sha256=digest(vcd), tsv_sha256=digest(tmp/'activity.tsv'),
                    undriven_vector_holes=dict(Counter(k.split('[')[0] for k in unused)))
    result['activity'] = activity
    result['power'] = audit('power','tt','power_vcd')
    require(result['power']['data_ports'] == 79, 'Input count')
    result.update(block_checks_passed=True, foundry_signoff=False, scan_rebuilt=False,
                  full_chip=False, zero_roundoff_at_100fs=False, all_static_checks_annotated=False)
    return result


if __name__ == '__main__':
    build, route, post = (Path(arg).resolve(strict=True) for arg in sys.argv[1:])
    with tempfile.TemporaryDirectory(dir=post) as scratch:
        print(json.dumps(collect(build,route,post,Path(scratch)), indent=2, allow_nan=False))
