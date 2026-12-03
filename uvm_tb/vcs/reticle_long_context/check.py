from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from long_context_results import check

check(sys.argv[1],32)
