#!/bin/bash
set -euo pipefail

mkdir -p .build
cp src/Transfer.ml .build/
cd .build
"${WASOCAML:-ocamlopt}" -O2 -o depot-flambda Transfer.ml > compile.log 2>&1
wasm-tools print depot-flambda.wasm -o flambda-module.wat
python3 ../src/core-adapter.py
wasm-tools parse adapted.wat -o adapted.wasm
wasm-metadce --all-features --disable-custom-descriptors adapted.wasm --graph-file=../src/roots.json -o ../out.wasm > removed.log
