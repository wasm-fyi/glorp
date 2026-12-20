#!/usr/bin/env node
/**
 * Disassembles all emitted out.wasm binaries via `wasm-tools print` and audits:
 *   - Exact Wasm 1.0 (MVP) opcode coverage
 *   - Exact Wasm 2.0 proposal & SIMD opcode coverage
 *   - Exact Wasm 3.0 proposal (GC, typed funcrefs, tail-call, exceptions, multi-memory,
 *     memory64, relaxed-simd, extended-const, branch-hinting) opcode coverage
 *   - Language, category, compiler, and binary size distribution per tier
 */
import { execFile } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';
import { deserialize, serialize } from 'node:v8';
import { coreSections, functionBodySizes, linearMemories } from './core-module.mjs';

const execFileAsync = promisify(execFile);
const REPO_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');

// Complete canonical instruction lists per Wasm specification version
const WASM1_OPCODES = [
  // Control
  'unreachable', 'nop', 'block', 'loop', 'if', 'else', 'br', 'br_if', 'br_table', 'return', 'call', 'call_indirect',
  // Parametric
  'drop', 'select',
  // Variable
  'local.get', 'local.set', 'local.tee', 'global.get', 'global.set',
  // Memory
  'i32.load', 'i64.load', 'f32.load', 'f64.load',
  'i32.load8_s', 'i32.load8_u', 'i32.load16_s', 'i32.load16_u',
  'i64.load8_s', 'i64.load8_u', 'i64.load16_s', 'i64.load16_u', 'i64.load32_s', 'i64.load32_u',
  'i32.store', 'i64.store', 'f32.store', 'f64.store',
  'i32.store8', 'i32.store16', 'i64.store8', 'i64.store16', 'i64.store32',
  'memory.size', 'memory.grow',
  // Constants
  'i32.const', 'i64.const', 'f32.const', 'f64.const',
  // i32 comparisons & ops
  'i32.eqz', 'i32.eq', 'i32.ne', 'i32.lt_s', 'i32.lt_u', 'i32.gt_s', 'i32.gt_u', 'i32.le_s', 'i32.le_u', 'i32.ge_s', 'i32.ge_u',
  'i32.clz', 'i32.ctz', 'i32.popcnt',
  'i32.add', 'i32.sub', 'i32.mul', 'i32.div_s', 'i32.div_u', 'i32.rem_s', 'i32.rem_u',
  'i32.and', 'i32.or', 'i32.xor', 'i32.shl', 'i32.shr_s', 'i32.shr_u', 'i32.rotl', 'i32.rotr',
  // i64 comparisons & ops
  'i64.eqz', 'i64.eq', 'i64.ne', 'i64.lt_s', 'i64.lt_u', 'i64.gt_s', 'i64.gt_u', 'i64.le_s', 'i64.le_u', 'i64.ge_s', 'i64.ge_u',
  'i64.clz', 'i64.ctz', 'i64.popcnt',
  'i64.add', 'i64.sub', 'i64.mul', 'i64.div_s', 'i64.div_u', 'i64.rem_s', 'i64.rem_u',
  'i64.and', 'i64.or', 'i64.xor', 'i64.shl', 'i64.shr_s', 'i64.shr_u', 'i64.rotl', 'i64.rotr',
  // f32 comparisons & ops
  'f32.eq', 'f32.ne', 'f32.lt', 'f32.gt', 'f32.le', 'f32.ge',
  'f32.abs', 'f32.neg', 'f32.ceil', 'f32.floor', 'f32.trunc', 'f32.nearest', 'f32.sqrt',
  'f32.add', 'f32.sub', 'f32.mul', 'f32.div', 'f32.min', 'f32.max', 'f32.copysign',
  // f64 comparisons & ops
  'f64.eq', 'f64.ne', 'f64.lt', 'f64.gt', 'f64.le', 'f64.ge',
  'f64.abs', 'f64.neg', 'f64.ceil', 'f64.floor', 'f64.trunc', 'f64.nearest', 'f64.sqrt',
  'f64.add', 'f64.sub', 'f64.mul', 'f64.div', 'f64.min', 'f64.max', 'f64.copysign',
  // Conversions
  'i32.wrap_i64',
  'i32.trunc_f32_s', 'i32.trunc_f32_u', 'i32.trunc_f64_s', 'i32.trunc_f64_u',
  'i64.extend_i32_s', 'i64.extend_i32_u',
  'i64.trunc_f32_s', 'i64.trunc_f32_u', 'i64.trunc_f64_s', 'i64.trunc_f64_u',
  'f32.convert_i32_s', 'f32.convert_i32_u', 'f32.convert_i64_s', 'f32.convert_i64_u', 'f32.demote_f64',
  'f64.convert_i32_s', 'f64.convert_i32_u', 'f64.convert_i64_s', 'f64.convert_i64_u', 'f64.promote_f32',
  'i32.reinterpret_f32', 'i64.reinterpret_f64', 'f32.reinterpret_i32', 'f64.reinterpret_i64',
];

const WASM2_PROPOSALS = {
  'sign-extension': ['i32.extend8_s', 'i32.extend16_s', 'i64.extend8_s', 'i64.extend16_s', 'i64.extend32_s'],
  'saturating-float-to-int': [
    'i32.trunc_sat_f32_s', 'i32.trunc_sat_f32_u', 'i32.trunc_sat_f64_s', 'i32.trunc_sat_f64_u',
    'i64.trunc_sat_f32_s', 'i64.trunc_sat_f32_u', 'i64.trunc_sat_f64_s', 'i64.trunc_sat_f64_u',
  ],
  'bulk-memory': ['memory.init', 'data.drop', 'memory.copy', 'memory.fill', 'table.init', 'elem.drop', 'table.copy'],
  'reference-types': ['ref.null', 'ref.is_null', 'ref.func', 'table.get', 'table.set', 'table.size', 'table.grow', 'table.fill'],
  'simd-core': [
    'v128.load', 'v128.load8x8_s', 'v128.load8x8_u', 'v128.load16x4_s', 'v128.load16x4_u',
    'v128.load32x2_s', 'v128.load32x2_u', 'v128.load8_splat', 'v128.load16_splat',
    'v128.load32_splat', 'v128.load64_splat', 'v128.load32_zero', 'v128.load64_zero',
    'v128.store', 'v128.load8_lane', 'v128.load16_lane', 'v128.load32_lane', 'v128.load64_lane',
    'v128.store8_lane', 'v128.store16_lane', 'v128.store32_lane', 'v128.store64_lane',
    'v128.const', 'i8x16.shuffle', 'i8x16.swizzle',
    'i8x16.splat', 'i16x8.splat', 'i32x4.splat', 'i64x2.splat', 'f32x4.splat', 'f64x2.splat',
    'i8x16.extract_lane_s', 'i8x16.extract_lane_u', 'i8x16.replace_lane',
    'i16x8.extract_lane_s', 'i16x8.extract_lane_u', 'i16x8.replace_lane',
    'i32x4.extract_lane', 'i32x4.replace_lane', 'i64x2.extract_lane', 'i64x2.replace_lane',
    'f32x4.extract_lane', 'f32x4.replace_lane', 'f64x2.extract_lane', 'f64x2.replace_lane',
    'v128.not', 'v128.and', 'v128.andnot', 'v128.or', 'v128.xor', 'v128.bitselect', 'v128.any_true',
    'i8x16.abs', 'i8x16.neg', 'i8x16.popcnt', 'i8x16.all_true', 'i8x16.bitmask',
    'i8x16.narrow_i16x8_s', 'i8x16.narrow_i16x8_u', 'i8x16.shl', 'i8x16.shr_s', 'i8x16.shr_u',
    'i8x16.add', 'i8x16.add_sat_s', 'i8x16.add_sat_u', 'i8x16.sub', 'i8x16.sub_sat_s', 'i8x16.sub_sat_u',
    'i8x16.min_s', 'i8x16.min_u', 'i8x16.max_s', 'i8x16.max_u', 'i8x16.avgr_u',
    'i8x16.eq', 'i8x16.ne', 'i8x16.lt_s', 'i8x16.lt_u', 'i8x16.gt_s', 'i8x16.gt_u', 'i8x16.le_s', 'i8x16.le_u', 'i8x16.ge_s', 'i8x16.ge_u',
    'i16x8.extadd_pairwise_i8x16_s', 'i16x8.extadd_pairwise_i8x16_u',
    'i16x8.abs', 'i16x8.neg', 'i16x8.q15mulr_sat_s', 'i16x8.all_true', 'i16x8.bitmask',
    'i16x8.narrow_i32x4_s', 'i16x8.narrow_i32x4_u',
    'i16x8.extend_low_i8x16_s', 'i16x8.extend_high_i8x16_s', 'i16x8.extend_low_i8x16_u', 'i16x8.extend_high_i8x16_u',
    'i16x8.shl', 'i16x8.shr_s', 'i16x8.shr_u', 'i16x8.add', 'i16x8.add_sat_s', 'i16x8.add_sat_u',
    'i16x8.sub', 'i16x8.sub_sat_s', 'i16x8.sub_sat_u', 'i16x8.mul',
    'i16x8.min_s', 'i16x8.min_u', 'i16x8.max_s', 'i16x8.max_u', 'i16x8.avgr_u',
    'i16x8.extmul_low_i8x16_s', 'i16x8.extmul_high_i8x16_s', 'i16x8.extmul_low_i8x16_u', 'i16x8.extmul_high_i8x16_u',
    'i16x8.eq', 'i16x8.ne', 'i16x8.lt_s', 'i16x8.lt_u', 'i16x8.gt_s', 'i16x8.gt_u', 'i16x8.le_s', 'i16x8.le_u', 'i16x8.ge_s', 'i16x8.ge_u',
    'i32x4.extadd_pairwise_i16x8_s', 'i32x4.extadd_pairwise_i16x8_u',
    'i32x4.abs', 'i32x4.neg', 'i32x4.all_true', 'i32x4.bitmask',
    'i32x4.extend_low_i16x8_s', 'i32x4.extend_high_i16x8_s', 'i32x4.extend_low_i16x8_u', 'i32x4.extend_high_i16x8_u',
    'i32x4.shl', 'i32x4.shr_s', 'i32x4.shr_u', 'i32x4.add', 'i32x4.sub', 'i32x4.mul',
    'i32x4.min_s', 'i32x4.min_u', 'i32x4.max_s', 'i32x4.max_u', 'i32x4.dot_i16x8_s',
    'i32x4.extmul_low_i16x8_s', 'i32x4.extmul_high_i16x8_s', 'i32x4.extmul_low_i16x8_u', 'i32x4.extmul_high_i16x8_u',
    'i32x4.eq', 'i32x4.ne', 'i32x4.lt_s', 'i32x4.lt_u', 'i32x4.gt_s', 'i32x4.gt_u', 'i32x4.le_s', 'i32x4.le_u', 'i32x4.ge_s', 'i32x4.ge_u',
    'i64x2.abs', 'i64x2.neg', 'i64x2.all_true', 'i64x2.bitmask',
    'i64x2.extend_low_i32x4_s', 'i64x2.extend_high_i32x4_s', 'i64x2.extend_low_i32x4_u', 'i64x2.extend_high_i32x4_u',
    'i64x2.shl', 'i64x2.shr_s', 'i64x2.shr_u', 'i64x2.add', 'i64x2.sub', 'i64x2.mul',
    'i64x2.extmul_low_i32x4_s', 'i64x2.extmul_high_i32x4_s', 'i64x2.extmul_low_i32x4_u', 'i64x2.extmul_high_i32x4_u',
    'i64x2.eq', 'i64x2.ne', 'i64x2.lt_s', 'i64x2.gt_s', 'i64x2.le_s', 'i64x2.ge_s',
    'f32x4.ceil', 'f32x4.floor', 'f32x4.trunc', 'f32x4.nearest', 'f32x4.abs', 'f32x4.neg', 'f32x4.sqrt',
    'f32x4.add', 'f32x4.sub', 'f32x4.mul', 'f32x4.div', 'f32x4.min', 'f32x4.max', 'f32x4.pmin', 'f32x4.pmax',
    'f32x4.eq', 'f32x4.ne', 'f32x4.lt', 'f32x4.gt', 'f32x4.le', 'f32x4.ge',
    'f64x2.ceil', 'f64x2.floor', 'f64x2.trunc', 'f64x2.nearest', 'f64x2.abs', 'f64x2.neg', 'f64x2.sqrt',
    'f64x2.add', 'f64x2.sub', 'f64x2.mul', 'f64x2.div', 'f64x2.min', 'f64x2.max', 'f64x2.pmin', 'f64x2.pmax',
    'f64x2.eq', 'f64x2.ne', 'f64x2.lt', 'f64x2.gt', 'f64x2.le', 'f64x2.ge',
    'i32x4.trunc_sat_f32x4_s', 'i32x4.trunc_sat_f32x4_u',
    'f32x4.convert_i32x4_s', 'f32x4.convert_i32x4_u',
    'i32x4.trunc_sat_f64x2_s_zero', 'i32x4.trunc_sat_f64x2_u_zero',
    'f64x2.convert_low_i32x4_s', 'f64x2.convert_low_i32x4_u',
    'f32x4.demote_f64x2_zero', 'f64x2.promote_low_f32x4',
  ],
};

const WASM3_PROPOSALS = {
  gc: [
    'struct.new', 'struct.new_default', 'struct.get', 'struct.get_s', 'struct.get_u', 'struct.set',
    'array.new', 'array.new_default', 'array.new_fixed', 'array.new_data', 'array.new_elem',
    'array.get', 'array.get_s', 'array.get_u', 'array.set', 'array.len',
    'array.fill', 'array.copy', 'array.init_data', 'array.init_elem',
    'ref.test', 'ref.cast', 'br_on_cast', 'br_on_cast_fail',
    'ref.i31', 'i31.get_s', 'i31.get_u', 'ref.eq',
    'any.convert_extern', 'extern.convert_any',
  ],
  'typed-function-references': ['call_ref', 'ref.as_non_null', 'br_on_null', 'br_on_non_null'],
  'tail-call': ['return_call', 'return_call_indirect', 'return_call_ref'],
  exceptions: ['throw', 'throw_ref', 'try_table'],
  'relaxed-simd': [
    'i8x16.relaxed_swizzle', 'i32x4.relaxed_trunc_f32x4_s', 'i32x4.relaxed_trunc_f32x4_u',
    'i32x4.relaxed_trunc_f64x2_s_zero', 'i32x4.relaxed_trunc_f64x2_u_zero',
    'f32x4.relaxed_madd', 'f32x4.relaxed_nmadd', 'f64x2.relaxed_madd', 'f64x2.relaxed_nmadd',
    'i8x16.relaxed_laneselect', 'i16x8.relaxed_laneselect', 'i32x4.relaxed_laneselect', 'i64x2.relaxed_laneselect',
    'f32x4.relaxed_min', 'f32x4.relaxed_max', 'f64x2.relaxed_min', 'f64x2.relaxed_max',
    'i16x8.relaxed_q15mulr_s', 'i16x8.relaxed_dot_i8x16_i7x16_s', 'i32x4.relaxed_dot_i8x16_i7x16_add_s',
  ],
};

function discoverTierWorkloads(tier) {
  const root = path.join(REPO_ROOT, tier, 'workloads');
  const out = [];
  if (!fs.existsSync(root)) return out;
  for (const cat of fs.readdirSync(root).sort()) {
    const catDir = path.join(root, cat);
    if (!fs.statSync(catDir).isDirectory()) continue;
    for (const name of fs.readdirSync(catDir).sort()) {
      const wDir = path.join(catDir, name);
      const wasmPath = path.join(wDir, 'out.wasm');
      const metaPath = path.join(wDir, 'meta.json');
      if (fs.existsSync(wasmPath) && fs.existsSync(metaPath)) {
        out.push({ tier, cat, name, wasmPath, metaPath });
      }
    }
  }
  return out;
}

async function analysisCache() {
  const root = process.env.GLORP_COVERAGE_CACHE;
  if (!root) return null;
  const { stdout } = await execFileAsync('wasm-tools', ['--version'], { encoding: 'utf8' });
  const version = createHash('sha256')
    .update(stdout)
    .update(process.versions.v8)
    .update(fs.readFileSync(new URL(import.meta.url)))
    .update(fs.readFileSync(new URL('./core-module.mjs', import.meta.url)))
    .digest('hex');
  const directory = path.join(root, version);
  fs.mkdirSync(directory, { recursive: true });
  return directory;
}

function readMetrics(cacheFile) {
  if (cacheFile === null) return null;
  try {
    const metrics = deserialize(fs.readFileSync(cacheFile));
    if (metrics.opcodes instanceof Set && metrics.opcodeCounts instanceof Map &&
        metrics.bigrams instanceof Map && Array.isArray(metrics.functionShapes)) return metrics;
  } catch (error) {
    if (error.code && error.code !== 'ENOENT') throw error;
    // A missing or unreadable serialization must be regenerated.
  }
  return null;
}

async function analyzeWasm(item, cacheDirectory) {
  const meta = JSON.parse(fs.readFileSync(item.metaPath, 'utf8'));
  const binary = fs.readFileSync(item.wasmPath);
  const bytes = binary.length;
  const identity = { ...item, meta, bytes, language: meta.language || 'Unknown' };
  const cacheFile = cacheDirectory === null
    ? null
    : path.join(cacheDirectory, createHash('sha256').update(binary).digest('hex'));
  const cached = readMetrics(cacheFile);
  if (cached !== null) return { ...identity, ...cached };
  const disassembly = execFileAsync('wasm-tools', ['print', cacheFile === null ? item.wasmPath : '-'], {
    encoding: 'utf8',
    maxBuffer: 128 * 1024 * 1024,
  });
  if (cacheFile !== null) {
    // Disassemble the exact buffer used to derive the cache key.
    disassembly.child.stdin.on('error', () => {});
    disassembly.child.stdin.end(binary);
  }
  const { stdout } = await disassembly;

  const sections = coreSections(binary);
  const memories = linearMemories(sections);
  const sizes = functionBodySizes(sections);
  const sectionBytes = id => sections.filter(section => section.id === id)
    .reduce((total, section) => total + section.data.length, 0);
  const opcodes = new Set();
  const opcodeCounts = new Map();
  const bigrams = new Map();
  const functionShapes = [];
  let functionTokens = [];
  let body = false;
  let previous;
  let depth = 0;
  let maxDepth = 0;
  let maxFanout = 0;
  let maxInstructions = 0;
  let instructions = 0;
  let extendedConst = false;
  const finishFunction = () => {
    if (!body) return;
    functionShapes.push(createHash('sha256').update(functionTokens.join(' ')).digest('hex'));
    functionTokens = [];
    body = false;
  };
  for (const line of stdout.split('\n')) {
    if (line.startsWith('  (func ')) {
      finishFunction();
      body = true;
      previous = undefined;
      depth = 0;
      instructions = 0;
    } else if (line === '  )' || /^  \((?!;)/.test(line)) {
      finishFunction();
      if (/^  \((?:global|data|elem|table)\b/.test(line)) {
        const initializer = line.replace(/"(?:[^"\\]|\\.)*"|\(;.*?;\)|\$[^\s()]+/g, '');
        for (const token of initializer.match(/\b[a-z][\w.]*\b/g) ?? []) {
          if (INITIALIZER_OPCODES.has(token)) opcodes.add(token);
          if (/^i(?:32|64)\.(?:add|sub|mul)$/.test(token)) extendedConst = true;
        }
      }
    } else if (body) {
      const match = /^\s+([a-z][\w.]*)\b([^;]*)/.exec(line);
      if (!match) continue;
      const [, op, operands] = match;
      opcodes.add(op);
      opcodeCounts.set(op, (opcodeCounts.get(op) ?? 0) + 1);
      functionTokens.push(op);
      if (previous) {
        const pair = `${previous} ${op}`;
        bigrams.set(pair, (bigrams.get(pair) ?? 0) + 1);
      }
      previous = op;
      maxInstructions = Math.max(maxInstructions, ++instructions);
      if (['block', 'loop', 'if', 'try_table', 'try'].includes(op)) maxDepth = Math.max(maxDepth, ++depth);
      if (op === 'end') depth--;
      if (op === 'br_table') {
        // The final operand is the default label, and is also a possible destination.
        maxFanout = Math.max(maxFanout, operands.trim().split(/\s+/).length);
      }
    }
  }
  finishFunction();
  if (functionShapes.length !== sizes.length) {
    throw new Error(`Disassembled ${functionShapes.length} of ${sizes.length} functions: ${item.wasmPath}`);
  }
  const moduleShape = createHash('sha256').update(functionShapes.toSorted().join('')).digest('hex');

  const metrics = {
    opcodes,
    opcodeCounts,
    bigrams,
    functionShapes,
    moduleShape,
    sectionBytes: { code: sectionBytes(10), data: sectionBytes(11), custom: sectionBytes(0) },
    complexity: {
      nesting_depth: maxDepth,
      br_table_fanout: maxFanout,
      defined_functions: sizes.length,
      largest_function_bytes: sizes.reduce((a, b) => Math.max(a, b), 0),
      largest_function_instructions: maxInstructions,
    },
    structural: {
      multiMemory: memories.length > 1,
      memory64: memories.some(m => m.address === 'i64'),
      multiValue: /\(result\s+(?:i32|i64|f32|f64|v128|\(ref[^)]*\)|\w+ref)\s+(?:i32|i64|f32|f64|v128|\(ref[^)]*\)|\w+ref)/.test(stdout),
      mutableGlobal: exportedMutableGlobal(stdout),
      branchHinting: /^\s*\(@metadata\.code\.branch_hint/m.test(stdout),
      extendedConst,
      gcSubtyping: /^\s*\(type\s+[^\n]*\(sub\s+(?:final\s+)?(?:\$[^\s()]+|\d+)\s+\(/m.test(stdout),
      tailCall: WASM3_PROPOSALS['tail-call'].some(op => opcodes.has(op)),
      exceptions: WASM3_PROPOSALS.exceptions.some(op => opcodes.has(op)),
    },
  };
  if (cacheFile !== null) {
    const temporary = `${cacheFile}.${process.pid}.tmp`;
    fs.writeFileSync(temporary, serialize(metrics));
    fs.renameSync(temporary, cacheFile);
  }
  return { ...identity, ...metrics };
}

const INITIALIZER_OPCODES = new Set([
  'i32.const', 'i64.const', 'f32.const', 'f64.const', 'v128.const', 'global.get',
  'ref.null', 'ref.func', 'struct.new', 'struct.new_default', 'array.new', 'array.new_default',
  'array.new_fixed', 'ref.i31', 'i32.add', 'i32.sub', 'i32.mul', 'i64.add', 'i64.sub', 'i64.mul',
]);

function exportedMutableGlobal(wat) {
  const globals = [...wat.matchAll(/^  \(global\s+(\$[^\s()]+\s+)?\(;([0-9]+);\)\s+\(mut\s/gm)];
  const mutable = new Set(globals.flatMap(([, name, index]) => name ? [name.trim(), index] : [index]));
  return [...wat.matchAll(/^  \(export\s+"(?:[^"\\]|\\.)*"\s+\(global\s+([^\s)]+)\)\)/gm)]
    .some(([, global]) => mutable.has(global));
}

async function runPool(items, concurrency, fn) {
  const out = new Array(items.length);
  let i = 0;
  await Promise.all(
    Array.from({ length: Math.min(concurrency, items.length) }, async () => {
      while (true) {
        const idx = i++;
        if (idx >= items.length) break;
        out[idx] = await fn(items[idx]);
      }
    })
  );
  return out;
}

const DISTRIBUTIONS = ['backend_family', 'backend_kind', 'runtime_model', 'provenance'];
const INTERACTIONS = ['multiMemory', 'memory64', 'gcSubtyping', 'tailCall', 'exceptions'];

function summarize(tier, analyses, includeBigrams) {
  const allOps = new Set();
  const langCounts = {};
  const catCounts = {};
  const distribution = Object.fromEntries(DISTRIBUTIONS.map(key => [key, {}]));
  const interactions = Object.fromEntries(INTERACTIONS.map(a => [a, Object.fromEntries(INTERACTIONS.map(b => [b, 0]))]));
  const pairs = new Map();
  const opcodeCounts = new Map();
  const functionShapeCounts = new Map();
  const moduleShapeGroups = new Map();
  const auxiliaryBackends = {};
  const sizes = [];
  const structCounts = {
    multiMemory: 0, memory64: 0, multiValue: 0, mutableGlobal: 0,
    branchHinting: 0, extendedConst: 0, gcSubtyping: 0, tailCall: 0, exceptions: 0,
  };
  const increment = (counts, key) => { counts[key] = (counts[key] ?? 0) + 1; };
  const quantiles = (values) => {
    const sorted = values.sort((a, b) => a - b);
    return sorted.length ? {
      min: sorted[0], p50: sorted[Math.floor(sorted.length * 0.5)],
      p90: sorted[Math.floor(sorted.length * 0.9)], max: sorted.at(-1),
      total: sorted.reduce((a, b) => a + b, 0),
    } : null;
  };

  for (const a of analyses) {
    for (const op of a.opcodes) allOps.add(op);
    for (const [op, occurrences] of a.opcodeCounts) {
      const counts = opcodeCounts.get(op) ?? { occurrences: 0, modules: 0 };
      counts.occurrences += occurrences;
      counts.modules++;
      opcodeCounts.set(op, counts);
    }
    for (const shape of a.functionShapes) {
      functionShapeCounts.set(shape, (functionShapeCounts.get(shape) ?? 0) + 1);
    }
    const group = moduleShapeGroups.get(a.moduleShape) ?? [];
    group.push(`${a.tier}/${a.cat}/${a.name}`);
    moduleShapeGroups.set(a.moduleShape, group);
    increment(langCounts, a.language);
    increment(catCounts, a.cat);
    for (const field of DISTRIBUTIONS) increment(distribution[field], a.meta[field] ?? 'unknown');
    for (const family of a.meta.additional_backend_families ?? []) increment(auxiliaryBackends, family);
    for (const [pair, occurrences] of a.bigrams) {
      const counts = pairs.get(pair) ?? { occurrences: 0, modules: 0 };
      counts.occurrences += occurrences;
      counts.modules++;
      pairs.set(pair, counts);
    }
    sizes.push(a.bytes);
    for (const k of Object.keys(structCounts)) {
      if (a.structural[k]) structCounts[k]++;
    }
    for (const left of INTERACTIONS.filter(k => a.structural[k])) {
      for (const right of INTERACTIONS.filter(k => a.structural[k])) interactions[left][right]++;
    }
  }
  const bigrams = [...pairs].map(([pair, counts]) => ({ pair, ...counts }))
    .sort((a, b) => b.occurrences - a.occurrences || a.pair.localeCompare(b.pair));
  const sharedModuleShapes = [...moduleShapeGroups].filter(([, ids]) => ids.length > 1)
    .sort(([a, left], [b, right]) => right.length - left.length || a.localeCompare(b))
    .map(([fingerprint, ids]) => ({ fingerprint, workloads: ids }));
  const report = {
    tier,
    count: analyses.length,
    languages: langCounts,
    categories: catCounts,
    ...distribution,
    additional_backend_families: auxiliaryBackends,
    size_bytes: quantiles(sizes),
    section_payload_bytes: Object.fromEntries(['code', 'data', 'custom'].map(section => [
      section, quantiles(analyses.map(a => a.sectionBytes[section])),
    ])),
    structural: structCounts,
    feature_interactions: interactions,
    complexity: Object.fromEntries(Object.keys(analyses[0]?.complexity ?? {}).map(key => [
      key, quantiles(analyses.map(a => a.complexity[key])),
    ])),
    opcode_bigrams: { distinct: pairs.size, pairs: includeBigrams ? bigrams : bigrams.slice(0, 12) },
    opcode_frequencies: [...opcodeCounts].map(([opcode, counts]) => ({ opcode, ...counts }))
      .sort((a, b) => b.occurrences - a.occurrences || a.opcode.localeCompare(b.opcode)),
    normalized_opcode_shapes: {
      defined_functions: analyses.reduce((count, a) => count + a.functionShapes.length, 0),
      distinct_functions: functionShapeCounts.size,
      distinct_modules: moduleShapeGroups.size,
      shared_module_shapes: sharedModuleShapes,
    },
    coverage: {},
  };

  const checkList = (name, list) => {
    const hit = list.filter((op) => allOps.has(op));
    const missing = list.filter((op) => !allOps.has(op));
    report.coverage[name] = {
      hit: hit.length,
      total: list.length,
      pct: list.length ? Number(((hit.length / list.length) * 100).toFixed(1)) : 100,
      missing,
    };
  };

  checkList('wasm1-mvp', WASM1_OPCODES);
  if (tier !== 'v1') {
    for (const [prop, list] of Object.entries(WASM2_PROPOSALS)) {
      checkList(prop, list);
    }
  }
  if (tier === 'v3' || tier === 'overall') {
    for (const [prop, list] of Object.entries(WASM3_PROPOSALS)) {
      checkList(prop, list);
    }
  }
  return report;
}

async function main() {
  const jsonMode = process.argv.includes('--json');
  const showMissing = process.argv.includes('--missing');
  const tiers = process.argv.filter((a) => ['v1', 'v2', 'v3'].includes(a));
  const targetTiers = tiers.length ? tiers : ['v1', 'v2', 'v3'];
  const cache = await analysisCache();

  const full = {};
  const analyses = [];
  for (const t of targetTiers) {
    const items = await runPool(discoverTierWorkloads(t), Math.min(os.cpus().length, 10),
      item => analyzeWasm(item, cache));
    full[t] = summarize(t, items, jsonMode);
    analyses.push(...items);
  }
  const highest = targetTiers.toSorted().at(-1);
  full.overall = { ...summarize(highest, analyses, jsonMode), tier: 'overall' };

  if (jsonMode) {
    console.log(JSON.stringify(full, null, 2));
    return;
  }

  for (const t of [...targetTiers, 'overall']) {
    const r = full[t];
    console.log(`\n==================== ${t.toUpperCase()} (${r.count} workloads) ====================`);
    if (r.size_bytes) {
      const kb = (n) => `${(n / 1024).toFixed(1)} KiB`;
      console.log(`Size: min=${kb(r.size_bytes.min)} p50=${kb(r.size_bytes.p50)} p90=${kb(r.size_bytes.p90)} max=${kb(r.size_bytes.max)} total=${kb(r.size_bytes.total)}`);
    }
    console.log('Languages:', Object.entries(r.languages).sort((a, b) => b[1] - a[1]).map(([k, v]) => `${k}:${v}`).join(', ') || '(none)');
    console.log('Categories:', Object.keys(r.categories).length, 'active');
    console.log('Structural features:', Object.entries(r.structural).filter(([, v]) => v > 0).map(([k, v]) => `${k}:${v}`).join(', ') || '(none)');
    for (const field of DISTRIBUTIONS) {
      console.log(`${field}: ${Object.entries(r[field]).map(([k, n]) => `${k}=${n}`).join(', ')}`);
    }
    console.log('Additional producers:', r.additional_backend_families);
    console.log('Complexity (p50 / p90 / max):');
    for (const [metric, { p50, p90, max }] of Object.entries(r.complexity)) {
      console.log(`  ${metric}: ${p50} / ${p90} / ${max}`);
    }
    console.log('Feature interactions (modules):');
    console.table(r.feature_interactions);
    console.log(`Opcode bigrams: ${r.opcode_bigrams.distinct} distinct static pairs`);
    for (const { pair, occurrences, modules } of r.opcode_bigrams.pairs) {
      console.log(`  ${pair}: ${occurrences} occurrences across ${modules} modules`);
    }
    console.log('Opcode coverage:');
    for (const [name, c] of Object.entries(r.coverage)) {
      console.log(`  ${name.padEnd(28)} ${String(c.hit).padStart(3)}/${String(c.total).padEnd(3)} (${c.pct}%)`);
      if (showMissing && c.missing.length > 0) {
        console.log(`    missing: ${c.missing.join(', ')}`);
      }
    }
  }
}

main();
