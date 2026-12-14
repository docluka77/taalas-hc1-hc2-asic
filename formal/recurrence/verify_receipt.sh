#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 -B formal/recurrence/receipt.py "$1" | cmp formal/recurrence/results.json -
python3 -B formal/recurrence/mapping.py "$2" "$1/map10" "$1/oldcompare" "$1/compare" | cmp formal/recurrence/mapping.json -
