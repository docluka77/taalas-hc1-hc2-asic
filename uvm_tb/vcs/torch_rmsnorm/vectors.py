"""Independent CPU RMSNorm reference. All arithmetic inputs use signed Q8.8."""
import json
import os
import sys
from pathlib import Path
import torch
import torch.nn.functional as F


def pack(values):
    return sum((int(x) & 65535) << (16*i) for i, x in enumerate(values))


def generate(path, seed):
    rng = torch.Generator().manual_seed(seed)
    with path.open("w") as f:
        for case in range(192):
            dim = (48, 64)[case % 2]
            index = case // 2
            eps = (4, 1, 256, 65535)[index % 4]
            levels = (0, 1, -1, 256, -256, 127, -1024, 4096,
                      8, -7, 31, -64, 512, -2048, 16384, -32768)
            radius = (8, 256, 2048, 32768)[index % 4]
            x = (torch.full((dim,), levels[index]) if index < 16 else
                 torch.randint(-radius, radius, (dim,), generator=rng))
            gamma = torch.randint(-512, 513, (16,), generator=rng)
            if index < 16:
                gamma.fill_(256)
            var = int(x.square().sum()) // dim + eps
            gain = int(torch.rsqrt(torch.tensor(var, dtype=torch.float64))*65536)
            gain = min(65535, max(1, gain))
            y = F.rms_norm(x.double()/256, (dim,), gamma.double().repeat(dim//16)/256,
                           eps=eps/65536)
            ideal = torch.floor(y*256+0.5).clamp(-32768,32767).long()
            print(dim, eps, var, gain, format(pack(x),"x"), format(pack(gamma),"x"),
                  format(pack(ideal),"x"), file=f)


if __name__ == "__main__":
    torch.set_num_threads(1)
    seed = int(os.environ.get("OPLIB_SEED", "41021"))
    for i in range(2):
        generate(Path(sys.argv[1])/("vectors%d.txt" % i), seed+i)

    (Path(sys.argv[1])/"oracle.json").write_text(json.dumps(
        dict(torch=torch.__version__, device="cpu", seeds=[seed, seed+1]), indent=2)+"\n")
