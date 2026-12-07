"""Independent INT32 row sums for the eight Llama 3.1 8B matrix shapes."""
from pathlib import Path
import sys
import numpy as np

# Each row receives its own reproducible signed byte stream. Chunked generation
# keeps the oracle small even for the 128256 x 4096 classifier.
shapes = [('q',4096,4096), ('k',1024,4096), ('v',1024,4096), ('o',4096,4096),
          ('gate',14336,4096), ('up',14336,4096), ('down',4096,14336),
          ('classifier',128256,4096)]


def mix(index):
    word = index * np.uint32(0x9e3779b9)
    word ^= word >> 16
    word *= np.uint32(0x85ebca6b)
    return word ^ (word >> 13)


def generate(directory, classifier_only=False):
    with (directory/'rows.txt').open('w') as out:
        for number, (name, rows, width) in enumerate(shapes):
            if classifier_only and name!="classifier":
                continue
            print(name, rows, width, file=out)
            activation = mix(np.arange(width//4, dtype='<u4')+number*4096).view('i1').astype('i4')
            scores_scaled = []
            for first in range(0, rows, 128):
                end = min(rows, first+128)
                indices = np.arange(first*width//4, end*width//4, dtype='<u4')
                weights = mix(indices+np.uint32((number+1)*0x10000000)).view('i1')
                scores = weights.reshape(-1,width).astype('i4') @ activation
                scales = ((np.arange(first,end,dtype=np.int64)*251+17) % 65536)
                scores_scaled.extend((scores.astype(np.int64)*scales).tolist())
                for value in scores:
                    print(int(value), file=out)
            print(int(np.argmax(scores_scaled)), max(scores_scaled), file=out)


if __name__ == '__main__':
    generate(Path(sys.argv[1]), "--classifier-only" in sys.argv[2:])
