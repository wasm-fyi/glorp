import pathlib
import re
import subprocess

wasm = pathlib.Path("out.wasm")
body = subprocess.check_output(["wasm-tools", "print", wasm], text=True)
# The portable profile preserves the callee and returned values. Its fixtures
# bound the calls to the real task size, so the caller can return conventionally.
body = re.sub(
    r"^([ \t]*)return_(call(?:_indirect)?)([ \t]+[^\n]+)$",
    lambda match: match[1] + match[2] + match[3] + "\n" + match[1] + "return",
    body,
    flags=re.MULTILINE,
)
subprocess.run(["wasm-tools", "parse", "-o", "portable-input.wasm"], input=body, text=True, check=True)
options = ["--all-features", "--disable-custom-descriptors"]
if "relaxed_" in body:
    options += ["--remove-relaxed-simd"]
if any("i64" in line for line in body.splitlines() if line.startswith(("  (memory", "  (import"))):
    options += ["--memory64-lowering"]
if sum(line.startswith("  (memory") for line in body.splitlines()) > 1:
    options += ["--multi-memory-lowering-with-bounds-checks"]
subprocess.run(["wasm-opt", "portable-input.wasm", *options, "-O3", "-o", "portable-result.wasm"], check=True)
subprocess.run(["wasm-tools", "validate", "--features=wasm2", "portable-result.wasm"], check=True)
pathlib.Path("portable-result.wasm").replace(wasm)
pathlib.Path("portable-input.wasm").unlink()
