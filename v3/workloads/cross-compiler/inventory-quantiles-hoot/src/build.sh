#!/bin/bash
set -euo pipefail

mkdir -p .build
cp src/parcel.scm .build/
cd .build
"${HOOT_WASM:-hoot}" compile --r7rs -o guile11-parcel.wasm parcel.scm
wasm-tools print guile11-parcel.wasm -o guile11-parcel.wat
python3 ../src/capture-result.py
wasm-tools parse benchmark.wat -o adapted.wasm
wasm-metadce --all-features --disable-custom-descriptors adapted.wasm --graph-file=../src/roots.json -o ../out.wasm > removed.log
