#!/bin/bash
set -euo pipefail

mkdir -p .build
cp src/{WaterAllocation.hs,initialize.c,local-services.wat} .build/
cd .build
"${GHC_WASM:-wasm32-wasi-ghc}" -O2 -no-hs-main -optl-mexec-model=reactor \
    -optl-Wl,--export=benchmark WaterAllocation.hs initialize.c -o allocation.wasm
wasm-tools parse local-services.wat -o services.wasm
wasm-merge --all-features --disable-custom-descriptors allocation.wasm reactor services.wasm wasi_snapshot_preview1 -o merged.wasm
wasm-tools print merged.wasm -o linked.wat
python3 ../src/start-reactor.py
wasm-tools parse initialized.wat -o ../out.wasm
