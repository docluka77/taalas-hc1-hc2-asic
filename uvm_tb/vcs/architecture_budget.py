"""Compute architecture requirements. No projected configuration is a measured score."""
import json
from pathlib import Path
import sys

D, FF, VOCAB, LAYERS, Q, KV, HEAD = 4096,14336,128256,32,32,8,128
TARGET = 17000


def budget(measured, mhz=50):
    if (measured["active"],measured["prompt"],measured["outputs_per_user"],
        measured["layer_vectors_checked"],measured["decode_intervals"]) != (1,1024,1024,65504,1023):
        raise ValueError("need the complete verified single-user workload")
    contexts = range(1025,2048)
    if measured["gap_increment_if_constant"] != LAYERS:
        raise ValueError("revisit the serial scan model for this revision")
    fixed = measured["first_gap_cycles"][0]-LAYERS*contexts.start
    observed = measured["mean_gap_cycles"]
    f = mhz*1e6
    sweep = []
    for width in [1,2,4,8,16,32,64,66,67,128]:
        gap = fixed + LAYERS*sum((c+width-1)//width for c in contexts)/len(contexts)
        if width==1 and gap!=observed:
            raise ValueError("scan accounting does not match measured mean")
        sweep.append(dict(positions_per_layer_cycle=width,ideal_cycles=gap,
                          hypothetical_tps=f/gap,required_mhz=TARGET*gap/1e6))
    avg = sum(contexts)/len(contexts)
    layer = 2*D*D+2*D*KV*HEAD+3*D*FF
    dense = LAYERS*layer+D*VOCAB
    attn = 2*LAYERS*Q*HEAD*avg
    storage = {}
    for bits in (4,8,16):
        size = LAYERS*2*KV*HEAD*bits//8
        storage[str(bits)] = dict(bytes_per_position=size,bytes_2048_one_user=size*2048,
                                  bytes_2048_64_users=size*2048*64,
                                  logical_scan_bytes_per_s=size*avg*TARGET)
    return dict(target_tps=TARGET,scenario_mhz=mhz,average_attended_positions=avg,
                measured_reduced_cycles=observed,non_scan_residual_cycles=fixed,
                reduced_ideal_scan_scenarios=sweep,full_dense_macs_per_token=dense,
                full_mean_attention_macs_per_token=attn,
                full_equivalent_mac_per_s=(dense+attn)*TARGET,
                full_mac_per_cycle_at_scenario=(dense+attn)*TARGET/f,
                full_kv_payload_by_bits=storage)


if __name__=="__main__":
    print(json.dumps(budget(json.loads(Path(sys.argv[1]).read_text())[-1]),indent=2))
