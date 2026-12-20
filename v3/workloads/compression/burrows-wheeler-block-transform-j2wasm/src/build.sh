#!/bin/bash
set -euo pipefail

project="$PWD"
source_root="$(realpath "${J2WASM_SOURCE:?Set J2WASM_SOURCE to the pinned J2CL source checkout}")"
mkdir -p .build/j2cl
rsync -a --exclude .git --exclude 'bazel-*' --exclude 'glorp_*' "$source_root/" .build/j2cl/
mkdir -p .build/j2cl/glorp_portfolio/burrows-wheeler-block-transform-j2wasm
cp src/{Workload.java,BUILD} .build/j2cl/glorp_portfolio/burrows-wheeler-block-transform-j2wasm/
cd .build/j2cl

bazel=(bazelisk "--output_user_root=${J2WASM_BAZEL_CACHE:-$project/.build/bazel}")
# Materialize the host C++ configuration before applying the Darwin-only correction.
"${bazel[@]}" query '@@rules_cc++cc_configure_extension+local_config_cc//:all' >/dev/null
if [[ "$(uname -s)" == Darwin ]]; then
    output_base="$("${bazel[@]}" info output_base)"
    python3 - "$output_base" <<'PY'
from pathlib import Path
import re
import sys

config = Path(sys.argv[1]) / "external/rules_cc++cc_configure_extension+local_config_cc/BUILD"
raw = config.read_text()
if '-fuse-ld=ld64.lld:' in raw:
    raw = re.sub(
        r'    link_flags = \["-fuse-ld=ld64\.lld:".*?    opt_link_flags = ',
        '    link_flags = ["-headerpad_max_install_names"],\n'
        '    link_libs = ["-lc++", "-lm"],\n    opt_link_flags = ',
        raw, flags=re.S, count=1,
    )
    config.write_text(raw.replace("supports_start_end_lib = True", "supports_start_end_lib = False"))
PY
fi
"${bazel[@]}" build --jobs=4 //glorp_portfolio/burrows-wheeler-block-transform-j2wasm:application.wasm
cp bazel-bin/glorp_portfolio/burrows-wheeler-block-transform-j2wasm/application.wasm "$project/out.wasm"
