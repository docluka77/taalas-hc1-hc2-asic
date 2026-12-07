"""Generate VCS input files using the independent integer model."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "golden_model"))
from hc1_layer_reference import write
from sample_reference import write_samples


def main():
    output, depth, mode = Path(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
    if mode == "full_id":
        # Hold the low byte constant while toggling each previously lost bit.
        ids = [53, *[53 | (1 << bit) for bit in range(8,20)], 511, 0, (1 << 20)-1]
        for name, opts in (("directed",dict(token_ids=ids)), ("feedback",dict(feedback_seed=309))):
            path = output / (name + ".hex")
            write(path, depth, 16, warm=True, users=1, full_id=True, **opts)
            write_samples(path, depth, depth == 32, output / (name + "-samples.hex"))
    elif mode == "embeddings":
        for group in range(16):
            write(output / ("embedding_%02d.hex" % group), depth, 16, offset=16*group)
    elif mode == "context":
        for name, users in (("wave", 8), ("serial", 1)):
            path = output / (name + ".hex")
            write(path, depth, 16, warm=True, users=users)
            write_samples(path, depth, depth == 32, output / (name + "-samples.hex"))
        for seed in (53, 91):
            name = "feedback_%d" % seed
            path = output / (name + ".hex")
            write(path, depth, 8, warm=True, users=1, feedback_seed=seed)
            write_samples(path, depth, depth == 32, output / (name + "-samples.hex"))
    else:
        raise ValueError(mode)


if __name__ == "__main__":
    main()
