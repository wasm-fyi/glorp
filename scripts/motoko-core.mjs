#!/usr/bin/env node
// Root the Motoko function through a normal source-level call. After compilation
// run the original memory/runtime initializer and the global-array initializer
// once. Expose the callable Int result for each subsequent benchmark iteration.
import fs from 'node:fs';

const wat = fs.readFileSync(0, 'utf8').trimEnd();
const lifecycle = /^  \(func \$_start[^\n]*\n    call \$trans_state3\n    call \$init\n    call \$trans_state4\n  \)$/m;
const init = /(^  \(func \$init[^\n]*\n[\s\S]*?)\n    i64.const 0\n    i64.const 0\n    call \$benchmark\n[\s\S]*?\n    call \$print_ptr\n  \)/m;
const start = /^  \(start (.+)\)$/m;
const exportStart = /^  \(export "_start" \(func \$_start\)\)$/m;
const entry = /^  \(func \$benchmark \(;\d+;\) \(type \d+\) \(param \$clos i64\) \(result i64\)$/m;
const originalStart = start.exec(wat)?.[1];
if (!lifecycle.test(wat) || !init.test(wat) || !entry.test(wat) || !originalStart || !exportStart.test(wat)) {
  throw new Error('Unexpected initializer or benchmark signature in Motoko 2.3.1 output');
}
const module = wat.replace(init, '$1\n  )')
  .replace(exportStart, '')
  .replace(start, '  (start $glorp_init)');
console.log(`${module.slice(0, -1)}
  (func $glorp_init (call ${originalStart}) (call $_start))
  (func (export "benchmark") (result i32)
    (local $tagged i64)
    (local.set $tagged (call $benchmark (i64.const 0)))
    ;; Small Motoko Int values use the low two bits as a tag.
    (if (i64.ne (i64.and (local.get $tagged) (i64.const 3)) (i64.const 2))
      (then unreachable))
    (i32.wrap_i64 (i64.shr_s (local.get $tagged) (i64.const 2))))
)`);
