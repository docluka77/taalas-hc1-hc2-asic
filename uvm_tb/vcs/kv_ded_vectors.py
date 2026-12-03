"""Fixed-point per-layer vectors for the requests around a KV slot clear."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'golden_model'))
from hc1_layer_reference import layer, rom, sample_token


def generate(path, depth):
    fault_slot = 63 if depth == 32 else 7
    requests = [(fault_slot, 0, 13, 0)]
    requests += [(1, pos, (53 + 31 * pos) % 256, 0) for pos in range(15)]
    requests += [(fault_slot, 1, 17, 1), (1, 15, 6, 0),
                 (fault_slot, 2, 25, 2), (1, 16, 37, 0),
                 (fault_slot, 0, 37, 0), (1, 17, 68, 0),
                 (fault_slot, 1, 145, 0)]
    histories = {}
    with path.open('w') as stream:
        for slot, pos, token, fault in requests:
            if pos == 0:
                histories[slot] = [[] for _ in range(depth)]
            payload = rom(0x5441e000, (token >> 6) & 3, token % 64) % (1 << 96)
            words = []
            for index in range(depth):
                output = layer(payload, index, histories[slot][index])[-1]
                payload = output % (1 << 96)
                header = (8 << 20) | (index << 12) | ((index + 1) << 6) | slot
                checksum = ((header >> 16) ^ (header >> 8) ^ header ^ 0x5a) & 255
                flit = (header << 104) | (checksum << 96) | payload
                words += [f'{output:064x}', f'{flit:032x}']
            sampled = sample_token(output, slot & 7 if depth == 32 else 0)
            print(slot, pos, f'{token:05x}', f'{sampled:05x}', fault, *words, file=stream)


if __name__ == '__main__':
    generate(Path(sys.argv[1]) / 'ded.hex', int(sys.argv[2]))
