"""Audit independent per-slot histories and measure accepted-to-sampled cycles."""
import json
from pathlib import Path
import re


def check(build, depth):
    build = Path(build)
    logs = list(build.glob('*_layer_test_3520/sim.log'))
    if len(logs) != 1:
        raise ValueError('expected one interleaved simulation')
    log = logs[0].read_text()
    serial = '+define+SERIAL_FRONT' in (build/'compile.log').open().readline()
    rates = re.findall(r'^MULTI_RATE tokens=(\d+) peak=(\d+) first_latency=(\d+) retire_span=(\d+) elapsed=(\d+)$', log, re.M)
    if len(rates) != 1 or '[NEW_UVM_PASS]' not in log:
        raise ValueError('missing measured run')
    count, peak, first, span, elapsed = map(int, rates[0])
    feedback = "+SLOT_FEEDBACK" in log.splitlines()[0]
    requested = int(re.search(r'\+TRIALS=(\d+)', log.splitlines()[0])[1])
    n, rem = divmod(count, 8)
    if count != requested or rem or n < 1 or peak < 2 or span <= 0 or first+span+1 != elapsed:
        raise ValueError('incomplete or nonconcurrent stream')

    def rows(tag):
        return sorted([int(x) for x in line.split()[1:]]
                      for line in log.splitlines() if line.startswith(tag+' '))

    stages, overlap = rows('LONG_COUNTS'), rows('INTERLEAVE_COUNTS')
    beats = 8*n*(n+1)//2
    if [r[:5] for r in stages] != [[i,count,count,count,beats] for i in range(depth)]:
        raise ValueError('incomplete layer or history')
    if [r[0] for r in overlap] != list(range(depth)):
        raise ValueError('missing scheduler counters')
    for layer, starts, hits, cycles, windows in overlap:
        if (starts != hits or starts != (0 if serial else count-1)
                or not 8*windows <= cycles <= 8*starts):
            raise ValueError('unexpected preview coverage at layer %d' % layer)
    if not serial and not feedback and overlap[0][4] != count-1:
        raise ValueError('ingress failed to cover the eight extra cycles')
    result = dict(layers=depth, feedback=feedback, interleave=not serial, positions_per_user=n,
                  tokens=count, peak_inflight=peak, first_latency=first,
                  retire_span=span, elapsed=elapsed, cycles_per_token=elapsed/count,
                  steady_cycles_per_token=span/(count-1), kv_beats=depth*beats,
                  rope_lanes=depth*count*16, flash_lanes=depth*count*64,
                  peak_codes=[max(r[i] for r in stages) for i in (5,6)],
                  layer_starts_hits_cycles_windows=overlap)
    stalls = list(build.glob('*_layer_test_3521/sim.log'))
    if stalls:
        stalled = stalls[0].read_text()
        if len(stalls)!=1 or 'FIFO_STALL_CHECK retired=16 blocked=32' not in stalled or '[NEW_UVM_PASS]' not in stalled:
            raise ValueError('missing full FIFO, blocked transfer or successful drain')
        result['full_fifo_drain_tokens'] = 32
    (build/'interleave.json').write_text(json.dumps(result,indent=2)+'\n')
