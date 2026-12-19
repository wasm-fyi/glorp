#!/usr/bin/env node
// Adapt Dart 3.14.3's synchronous standalone print channel to a single,
// bounded integer result. Calls outside that narrow ABI fail inside the module.
import fs from 'node:fs';

const wat = fs.readFileSync(0, 'utf8');
const lines = wat.trimEnd().split('\n');
const imports = lines.filter(line => line.startsWith('  (import '));
const invoke = lines.find(line => line.includes('(export "$invokeMain"'));
const entry = /\(func (\d+)\)\)$/.exec(invoke ?? '')?.[1];
const type = /\(param \(ref (\d+)\)\)/.exec(lines.find(line => line.startsWith(`  (func (;${entry};)`)) ?? '')?.[1];
if (!type || !lines.includes(`  (type (;${type};) (array (mut externref)))`)) {
  throw new Error('Unexpected Dart standalone entry point');
}

const bodies = {
  print: '(if (i32.ne (global.get $glorp_checksum) (i32.const -1)) (then unreachable))\n' +
    '(global.set $glorp_checksum (i31.get_u (ref.cast (ref i31) (any.convert_extern (local.get 0)))))',
  i64ToString: '(if (i32.ne (local.get 1) (i32.const 10)) (then unreachable))\n' +
    '(if (i64.ge_u (local.get 0) (i64.const 16777216)) (then unreachable))\n' +
    '(extern.convert_any (ref.i31 (i32.wrap_i64 (local.get 0))))',
  stringFromAsciiBytes: '',
  stringBufferCreate: 'unreachable',
  stringLength: 'unreachable',
  stringBufferWriteString: 'unreachable',
  stringBufferToString: 'unreachable',
  stackTraceGetCurrent: 'unreachable',
  stackTraceToString: 'unreachable',
};

for (const [index, line] of imports.entries()) {
  const match = /^  \(import "dart" "([^"]+)" \(func \(;(\d+);\) (.*)\)\)$/.exec(line);
  if (!match || Number(match[2]) !== index || !Object.hasOwn(bodies, match[1])) {
    throw new Error(`Unrecognized Dart import: ${line}`);
  }
  const [, name, , signature] = match;
  let body = bodies[name];
  if (name === 'stringFromAsciiBytes') {
    const bytes = /\(param \(ref (\d+)\) i32 i32\)/.exec(signature)?.[1];
    if (!bytes || !lines.includes(`  (type (;${bytes};) (array (mut i8)))`)) {
      throw new Error('Unexpected Dart ASCII array type');
    }
    body = `(local $n i32) (local $digit i32)
      (if (i32.gt_u (local.get 2) (i32.const 8)) (then unreachable))
      (block $done (loop $digit_loop
        (br_if $done (i32.eqz (local.get 2)))
        (local.set $digit
          (i32.sub (array.get_u ${bytes} (local.get 0) (local.get 1)) (i32.const 48)))
        (if (i32.gt_u (local.get $digit) (i32.const 9)) (then unreachable))
        (local.set $n (i32.add (i32.mul (local.get $n) (i32.const 10)) (local.get $digit)))
        (local.set 1 (i32.add (local.get 1) (i32.const 1)))
        (local.set 2 (i32.sub (local.get 2) (i32.const 1)))
        (br $digit_loop)
      ))
      (if (i32.ge_u (local.get $n) (i32.const 16777216)) (then unreachable))
      (extern.convert_any (ref.i31 (local.get $n)))`;
  }
  lines[lines.indexOf(line)] = `  (func ${signature}\n    ${body})`;
}
lines[lines.indexOf(invoke)] = '';
lines.pop();
lines.push(`  (global $glorp_checksum (mut i32) (i32.const -1))
  (func (export "benchmark") (result i32)
    (global.set $glorp_checksum (i32.const -1))
    (call ${entry} (array.new_fixed ${type} 0))
    (if (i32.eq (global.get $glorp_checksum) (i32.const -1)) (then unreachable))
    (global.get $glorp_checksum))
)`);
console.log(lines.join('\n'));
