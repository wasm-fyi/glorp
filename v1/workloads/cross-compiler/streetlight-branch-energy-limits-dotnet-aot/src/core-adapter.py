"""Supply deterministic process-local services for the bundled C# reactor."""

from pathlib import Path
import re

wat = Path("raw.wat").read_text()
realloc = re.search(r'^  \(export "cabi_realloc" \(func (\d+)\)\)$', wat, re.M)[1]
helpers = []
signature = re.compile(r'^  \(import "([^"]+)" "([^"]+)" \(func \(;(\d+);\) \(type (\d+)\)((?: \(param [^()]*\)| \(result [^()]*\))*)\)\)$', re.M)
for import_info in signature.finditer(wat):
    module, name, index, type_index, _ = import_info.groups()
    assert len(helpers) == int(index)
    body = "unreachable"
    if name.startswith("[resource-drop]"):
        body = ""
    elif name in ("get-environment", "get-arguments", "get-directories"):
        body = "local.get 0 i64.const 0 i64.store"
    elif name.startswith("get-terminal-"):
        body = "local.get 0 i32.const 0 i32.store"
    elif name in ("get-stdin", "get-stdout", "get-stderr"):
        body = "i32.const " + str({"get-stdin": 0, "get-stdout": 1, "get-stderr": 2}[name])
    elif module.startswith("wasi:clocks/monotonic-clock") and name in ("now", "resolution"):
        body = "i64.const 1000000"
    elif module.startswith("wasi:clocks/wall-clock") and name in ("now", "resolution"):
        body = "local.get 0 i64.const 0 i64.store local.get 0 i32.const 0 i32.store offset=8"
    elif name == "get-random-bytes":
        body = f"""(local $buffer i32)
        i32.const 0 i32.const 0 i32.const 1 local.get 0 i32.wrap_i64 call {realloc}
        local.tee $buffer i32.const 71 local.get 0 i32.wrap_i64 memory.fill
        local.get 1 local.get $buffer i32.store
        local.get 1 local.get 0 i32.wrap_i64 i32.store offset=4"""
    label = re.sub(r'[^a-zA-Z0-9_.-]+', '-', name)
    helpers.append(f"  (func $local-{index}-{label} (type {type_index}) {body})")
assert len(helpers) == wat.count("\n  (import ")
wat = signature.sub("", wat)
first_fn = re.search(r'^  \(func ', wat, re.M)
assert first_fn
wat = wat[:first_fn.start()] + "\n".join(helpers) + "\n" + wat[first_fn.start():]
Path("adapted.wat").write_text(wat)
