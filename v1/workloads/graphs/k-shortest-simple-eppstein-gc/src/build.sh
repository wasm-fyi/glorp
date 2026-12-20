#!/bin/bash
set -euo pipefail

tier="$1"
mkdir -p .build
cp src/local-services.wat .build/local-services.wat
export GOOS=wasip1 GOARCH=wasm CGO_ENABLED=0 GOWASM=
if [[ "$tier" == v2 ]]; then
    GOWASM=satconv,signext
fi
go build -buildvcs=false -trimpath -buildmode=c-shared -ldflags='-s -w -buildid=' -o .build/raw.wasm ./src
cd .build
wasm-tools parse local-services.wat -o local-services.wasm
wasm-merge --all-features --disable-custom-descriptors raw.wasm reactor local-services.wasm wasi_snapshot_preview1 -o linked.wasm
if [[ "$tier" == v1 ]]; then
    wasm-opt linked.wasm --all-features --disable-custom-descriptors --disable-memory64 --disable-multimemory \
        --llvm-memory-copy-fill-lowering --llvm-nontrapping-fptoint-lowering --signext-lowering -o lowered.wasm
    mv lowered.wasm linked.wasm
fi
wasm-tools print linked.wasm -o linked.wat
python3 ../src/start-reactor.py
wasm-tools parse initialized.wat -o ../out.wasm
