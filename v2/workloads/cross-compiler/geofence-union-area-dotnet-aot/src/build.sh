#!/bin/bash
set -euo pipefail

root="$PWD"
tier="$1"
export WASI_SDK33="$(realpath "${WASI_SDK33:?Set WASI_SDK33 to the pinned WASI SDK 33.0 root}")"
pack_dir="${DOTNET_WASI_PACK:-$HOME/.dotnet/packs/Microsoft.NETCore.App.Runtime.Mono.wasi-wasm/11.0.1}"
native="$pack_dir/runtimes/wasi-wasm/native"
mkdir -p .build
cp src/* .build/
cd .build
chmod +x clang-with-wit.py
printf '%s\n' '{"sdk":{"version":"11.0.101","rollForward":"disable"}}' > global.json
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false
python3 - <<'OVERLAY'
import os
from pathlib import Path

base = Path(os.environ["WASI_SDK33"])
overlay = Path("sdk").resolve()
(overlay / "bin").mkdir(parents=True, exist_ok=True)
for source, dest in [(base, overlay), (base / "bin", overlay / "bin")]:
    for item in source.iterdir():
        link = dest / item.name
        if item.name == "bin" or link.is_symlink():
            continue
        link.symlink_to(Path("clang-with-wit.py").resolve() if item.name == "clang" else item)
OVERLAY
"$WASI_SDK33/bin/clang" --target=wasm32-unknown-wasip2 -O2 \
    -I"$native/include/mono-2.0" -c checksum-native.c -o checksum-native.o
dotnet publish -c Release -p:IncludeSourceRevisionInInformationalVersion=false -p:EnableSourceControlManagerQueries=false -p:Deterministic=true -p:_ExtraTrimmerArgs=--deterministic -p:PathMap="$PWD=/glorp" -p:DebugType=None -p:UsingWasiRuntimeWorkload=true -p:WasmBuildNative=true \
    -p:WASI_SDK_PATH="$PWD/sdk/" -p:WasmSingleFileBundle=true -p:InvariantGlobalization=true > publish.log 2>&1
mkdir -p isolated
wasm-tools component unbundle obj/Release/net11.0/wasi-wasm/wasm/for-publish/BasinDispatch.wasm \
    --module-dir isolated -o isolated/component.wasm
wasm-tools print isolated/unbundled-module0.wasm -o raw.wat
python3 core-adapter.py
wasm-tools parse adapted.wat -o adapted.wasm
wasm-metadce --all-features --disable-custom-descriptors adapted.wasm --graph-file=roots.json -o core.wasm > removed.log
if [[ "$tier" == v1 ]]; then
    wasm-opt core.wasm --all-features --disable-custom-descriptors --disable-memory64 --disable-multimemory \
        --llvm-memory-copy-fill-lowering --llvm-nontrapping-fptoint-lowering --signext-lowering -o "$root/out.wasm"
else
    cp core.wasm "$root/out.wasm"
fi
