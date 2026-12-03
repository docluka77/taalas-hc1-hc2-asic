import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from torch_stage_reference import check_suite

check_suite(Path(sys.argv[1]), 32)
