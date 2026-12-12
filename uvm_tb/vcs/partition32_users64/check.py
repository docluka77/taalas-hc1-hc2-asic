from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from partition8_users64.check import main

main(Path(sys.argv[1]), 32)
