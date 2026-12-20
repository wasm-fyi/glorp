"""Export the Wasocaml closure's scalar result through the core ABI."""

import re
from pathlib import Path

source = Path("flambda-module.wat").read_text()
functions = []
for match in re.finditer(r'^  \(import "js_runtime" "([^"]+)" \(func \(;(\d+);\) \(type (\d+)\).*\)\)$', source, re.M):
    name, index, type_index = match.groups()
    assert int(index) == len(functions)
    # With no output stream, flushing is a no-op. External I/O and math services are unavailable.
    functions.append(f"  (func (type {type_index})" + (")" if name == "flush" else " unreachable)"))
assert functions and len(functions)==source.count('\n  (import ')
source = re.sub(r'^  \(import "js_runtime".*$\n', '', source, flags=re.M)

export = re.search(r'^  \(export "benchmark_\d+" \(func (\d+)\)\)$', source, re.M)
assert export
function = export[1]
signature = re.search(rf'^  \(func \(;{function};\) \(type \d+\) \(param \(ref eq\) \(ref (\d+)\)\) \(result i32 \(ref eq\)\)', source, re.M)
assert signature
closure = re.search(rf'^  \(global \(;(\d+);\) \(ref \d+\) i32.const 1 ref.func {function} struct.new \d+\)$', source, re.M)
assert closure
start = re.search(r'^  \(func \(;\d+;\)', source, re.M)
assert start
source = source[:start.start()] + "\n".join(functions) + "\n" + source[start.start():]
assert source.endswith("\n)\n")
source = source[:-3] + f"""\n  (func (export "benchmark") (result i32)
    (local $value (ref null eq))
    i32.const 0
    ref.i31
    global.get {closure[1]}
    ref.cast (ref {signature[1]})
    call {function}
    local.set $value
    if
      unreachable
    end
    local.get $value
    ref.cast (ref i31)
    i31.get_s)
)\n"""
Path("adapted.wat").write_text(source)
