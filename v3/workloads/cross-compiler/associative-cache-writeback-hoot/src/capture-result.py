"""Expose the value from Hoot's command return continuation as an i32."""

import re
from pathlib import Path

module = Path("guile11-parcel.wat").read_text()
export = re.search(r'^  \(export "main" \(func (\d+)\)\)$', module, re.M)
assert export
main = export[1]
function = re.search(rf'^  \(func \(;{main};\) \(type \d+\)\n    ref.func (\d+)\n', module, re.M)
assert function
continuation = function[1]
pattern = rf'^  \(func \(;{continuation};\) \(type (\d+)\) \(param i32 \(ref eq\) \(ref eq\) \(ref eq\)\)\)'
replacement = r"""  (func (type \1)
    local.get 0
    i32.const 1
    i32.ne
    if
      unreachable
    end
    local.get 1
    ref.cast (ref i31)
    i31.get_s
    i32.const 1
    i32.shr_s
    global.set $benchmark-result)"""
module, count = re.subn(pattern, replacement, module, flags=re.M)
assert count == 1
imports = []
for match in re.finditer(r'^  \(import "([^"]+)" "([^"]+)" \(func \(;(\d+);\) \(type (\d+)\).*\)\)$', module, re.M):
    _, _, index, type_index = match.groups()
    assert int(index)==len(imports)
    imports.append(f"  (func (type {type_index}) unreachable)")
assert len(imports) == module.count("\n  (import ")
module = re.sub(r'^  \(import .*$\n', '', module,flags=re.M)
first = re.search(r'^  \(func ', module,re.M)
assert first
module = module[:first.start()] + "\n".join(imports) + "\n" + module[first.start():]
assert module.endswith("\n)\n")
Path("benchmark.wat").write_text(module[:-3]+f"""
  (global $benchmark-result (mut i32) (i32.const 0))
  (func (export "benchmark") (result i32)
    call {main}
    global.get $benchmark-result)
)\n""")
