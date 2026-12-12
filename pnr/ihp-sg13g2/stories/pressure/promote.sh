#!/usr/bin/env bash
# Supply the original route directory, a bins.cpp output, and a new directory.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
r=$(realpath "$1")
bins=$(realpath "$2")
mkdir "$3"
cd "$3"
awk 'NR>1&&$3>0&&$4==0&&$1+100800<=9000000&&$2+100800<=9000000 {print $1/6300,$2/6300}' "$bins" >freebins
"${CXX:-g++}" -O2 -std=c++14 -Wall -static-libgcc -static-libstdc++ "$here/promote.cpp" -o promote
./promote freebins "$r/route.segments" candidate.segments >promotion.txt
python3 -B "$here/guide_patch.py" "$r/route.segments" candidate.segments "$r/route.guide" candidate.guide
