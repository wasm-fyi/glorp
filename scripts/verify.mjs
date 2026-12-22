#!/usr/bin/env node
/**
 * glorp strict tier validator & V8 + Wasmtime dual-oracle verifier.
 *
 * Usage:
 *   node scripts/verify.mjs <workload-dir | tier-dir | --all> [-j N] [--quiet]
 *     [--targets-file FILE]
 *     [--record-expected] [--report[=FILE]] [--memory-stability[=CALLS]] [--deterministic-profile]
 *
 * Set GLORP_ORACLE_TIMEOUT_MS to override the 180000 ms per-engine timeout.
 *
 * Enforces:
 *   1. Strict Wasm version tier compliance:
 *      - v1: passes wasm-tools validate --features=wasm1
 *      - v2: passes --features=wasm2 AND rejects under --features=wasm1
 *      - v3: passes --features=wasm3 AND rejects under --features=wasm2
 *   2. Zero imports (pure core ABI, imports: "none").
 *   3. V8 (d8) determinism across repeated calls in one instance.
 *   4. Wasmtime determinism across repeated calls in one instance (via --preload).
 *   5. Exact integer bit patterns from both engines and the declared checksum.
 *   6. Optional post-warm-up page-count stability for every linear memory.
 */
import { createHash } from 'node:crypto';
import { pathToFileURL, fileURLToPath } from 'node:url';
import { coreSections, hasImports, linearMemories, oracleTarget } from './core-module.mjs';
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const REPO_ROOT = fileURLToPath(new URL('..', import.meta.url));

function findExecutable(name) {
  for (const directory of (process.env.PATH ?? '').split(path.delimiter)) {
    const file = path.resolve(directory, name);
    try {
      fs.accessSync(file, fs.constants.X_OK);
      return file;
    } catch {
      // Continue searching PATH.
    }
  }
  return name;
}

// Official d8 distributions resolve their ICU data relative to argv[0].
const D8 = findExecutable('d8');
const ORACLE_TIMEOUT_MS = Number(process.env.GLORP_ORACLE_TIMEOUT_MS ?? 180_000);
if (!Number.isSafeInteger(ORACLE_TIMEOUT_MS) || ORACLE_TIMEOUT_MS <= 0) {
  throw new Error('GLORP_ORACLE_TIMEOUT_MS must be a positive integer');
}

function runAsync(cmd, args, opts = {}) {
  return execFileAsync(cmd, args, {
    encoding: 'utf8',
    maxBuffer: 16 * 1024 * 1024,
    timeout: opts.timeout ?? 60000,
    ...opts,
  });
}

async function runCheck(cmd, args, opts = {}) {
  try {
    const { stdout, stderr } = await runAsync(cmd, args, opts);
    return { ok: true, code: 0, stdout, stderr };
  } catch (err) {
    return {
      ok: false,
      code: err.code ?? err.signal ?? 1,
      exited: typeof err.code === 'number' && !err.killed,
      stdout: err.stdout ?? '',
      stderr: err.stderr || (err.killed ? `timed out after ${opts.timeout} ms` : err.stdout || err.message) || '',
    };
  }
}

function inferTier(workloadDir) {
  const rel = path.relative(REPO_ROOT, path.resolve(workloadDir));
  const first = rel.split(path.sep)[0];
  if (first === 'v1' || first === 'v2' || first === 'v3') return first;
  throw new Error(`Cannot infer tier (v1/v2/v3) from path: ${workloadDir}`);
}

function discoverWorkloads(targets) {
  const found = [];
  const visit = (dir) => {
    if (!fs.existsSync(dir)) return;
    const metaPath = path.join(dir, 'meta.json');
    if (fs.existsSync(metaPath)) {
      found.push(path.resolve(dir));
      return;
    }
    for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
      if (!ent.isDirectory()) continue;
      if (ent.name === 'node_modules' || ent.name === 'target' || ent.name === '_build' || ent.name.startsWith('.')) continue;
      visit(path.join(dir, ent.name));
    }
  };
  for (const t of targets) {
    if (t === '--all') {
      for (const tier of ['v1', 'v2', 'v3']) {
        visit(path.join(REPO_ROOT, tier, 'workloads'));
      }
    } else {
      const abs = path.resolve(t);
      if (fs.existsSync(path.join(abs, 'workloads'))) {
        visit(path.join(abs, 'workloads'));
      } else {
        visit(abs);
      }
    }
  }
  return [...new Set(found)].sort();
}

async function runV8Oracle(wasmPath, exportName, args, probe) {
  const js = `
const mod = new WebAssembly.Module(readbuffer(${JSON.stringify(wasmPath)}));
if (WebAssembly.Module.imports(mod).length !== 0) throw new Error("non-zero imports");
const { exports } = new WebAssembly.Instance(mod);
const fn = exports[${JSON.stringify(exportName)}];
if (typeof fn !== "function") throw new Error("missing benchmark export");
const args = ${JSON.stringify(args)}.map(a => a?.type === "i64" ? BigInt(a.value) : a);
const memories = ${JSON.stringify(probe.memories.map(m => m.name))};
const pages = () => memories.map(name => (exports[name].buffer.byteLength / 65536).toString());
const first = fn(...args);
const kind = typeof first === "bigint" ? "i64" : "i32";
const normalize = kind === "i64" ? v => BigInt.asUintN(64, v).toString() : v => (v >>> 0).toString();
const checksum = normalize(first);
for (let i = 1; i < ${probe.warmup}; i++) {
  if (normalize(fn(...args)) !== checksum) throw new Error("non-deterministic warm-up checksum");
}
const before = pages();
for (let i = 0; i < ${probe.calls}; i++) {
  if (normalize(fn(...args)) !== checksum) throw new Error("non-deterministic benchmark checksum");
}
print(JSON.stringify({ kind, checksum, before, after: pages() }));
`;
  const res = await runCheck(D8, ['-e', js], { timeout: ORACLE_TIMEOUT_MS });
  if (!res.ok) throw new Error(`d8 failed (rc=${res.code}): ${res.stderr || res.stdout}`);
  return JSON.parse(res.stdout.trim());
}

async function runWasmtimeOracle(wasmPath, exportName, args, retKind, tier, probe, deterministicProfile) {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'glorp-wt-'));
  try {
    const params = args.map(a => a?.type === 'i64' ? '(param i64)' : '(param i32)').join(' ');
    const values = args.map(a => a?.type === 'i64' ? `(i64.const ${a.value})` : `(i32.const ${a})`).join(' ');
    const memories = probe.memories.map(({ name, address, min, max, shared }, i) =>
      `(import "target" "${name}" (memory $m${i} ${address === 'i64' ? 'i64 ' : ''}${min}${max === undefined ? '' : ` ${max}`}${shared ? ' shared' : ''}))`
    ).join('\n');
    const memoryResults = probe.memories.map(() => 'i64').join(' ');
    const memorySizes = probe.memories.map(({ address }, i) => {
      const size = `(memory.size $m${i})`;
      return address === 'i64' ? size : `(i64.extend_i32_u ${size})`;
    }).join('\n');
    const check = `(if (${retKind}.ne (call $bench ${values}) (local.get $first)) (then unreachable))`;
    const wat = `(module
      (import "target" ${JSON.stringify(exportName)} (func $bench ${params} (result ${retKind})))
      ${memories}
      (func (export "verify") (result ${retKind} ${memoryResults} ${memoryResults})
        (local $first ${retKind})
        (local.set $first (call $bench ${values}))
        ${Array(probe.warmup - 1).fill(check).join('\n')}
        (local.get $first)
        ${memorySizes}
        ${Array(probe.calls).fill(check).join('\n')}
        ${memorySizes}
      )
    )`;
    const watPath = path.join(tmpDir, 'harness.wat');
    fs.writeFileSync(watPath, wat);

    const features = 'multi-value=y,simd=y,bulk-memory=y,reference-types=y';
    const wasm3 = 'relaxed-simd=y,function-references=y,gc=y,tail-call=y,exceptions=y,multi-memory=y,memory64=y,extended-const=y,branch-hinting=y';
    const options = [features];
    if (tier === 'v3') options.push(wasm3);
    if (deterministicProfile) options.push('nan-canonicalization=y,relaxed-simd-deterministic=y');
    const wtArgs = ['run', '-W', options.join(','),
      '--preload', `target=${wasmPath}`, '--invoke', 'verify', watPath];
    const res = await runCheck('wasmtime', wtArgs, { timeout: ORACLE_TIMEOUT_MS });
    if (!res.ok) throw new Error(`wasmtime failed (rc=${res.code}): ${res.stderr || res.stdout}`);
    const vals = res.stdout.trim().split(/\r?\n/).map(s => s.trim());
    const n = probe.memories.length;
    if (vals.length !== 1 + 2 * n || vals.some(v => !/^-?\d+$/.test(v))) {
      throw new Error(`unexpected wasmtime output: ${JSON.stringify(res.stdout)}`);
    }
    return {
      checksum: BigInt.asUintN(retKind === 'i64' ? 64 : 32, BigInt(vals[0])).toString(),
      before: vals.slice(1, 1 + n),
      after: vals.slice(1 + n),
    };
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function validateArgs(args) {
  if (!Array.isArray(args)) throw new Error('args must be an array');
  for (const a of args) {
    if (a?.type === 'i64' && /^-?\d+$/.test(a.value) &&
        BigInt(a.value) >= -(1n << 63n) && BigInt(a.value) < (1n << 64n)) continue;
    if (Number.isInteger(a) && a >= -(2 ** 31) && a < 2 ** 32) continue;
    throw new Error('args must contain only i32 integers or typed i64 integers');
  }
}

async function runOracles(wasmPath, bytes, tier, exportName, args, memoryCalls, deterministicProfile) {
  const sections = coreSections(bytes);
  if (hasImports(sections)) throw new Error('non-zero imports');
  const memories = memoryCalls ? linearMemories(sections) : [];
  const probe = { warmup: memoryCalls ? 4 : 1, calls: memoryCalls || 1, memories: [] };
  let temp;
  try {
    const instrumented = oracleTarget(bytes, sections, memories, exportName);
    if (instrumented.bytes !== bytes) {
      exportName = instrumented.exportName;
      probe.memories = instrumented.memories;
      temp = fs.mkdtempSync(path.join(os.tmpdir(), 'glorp-memory-'));
      wasmPath = path.join(temp, 'target.wasm');
      fs.writeFileSync(wasmPath, instrumented.bytes);
    }
    const v8 = await runV8Oracle(wasmPath, exportName, args, probe);
    const wt = await runWasmtimeOracle(wasmPath, exportName, args, v8.kind, tier, probe, deterministicProfile);
    if (v8.checksum !== wt.checksum) throw new Error(`V8 vs Wasmtime mismatch: ${v8.checksum} vs ${wt.checksum}`);
    for (const [engine, result] of [['V8', v8], ['Wasmtime', wt]]) {
      if (result.after.some((pages, i) => pages !== result.before[i])) {
        throw new Error(`${engine} linear memory grew after warm-up: ${result.before} -> ${result.after} pages`);
      }
    }
    return { checksum: v8.checksum, kind: v8.kind, memories: memories.length };
  } finally {
    if (temp) fs.rmSync(temp, { recursive: true, force: true });
  }
}

export async function verifyWorkload(workloadDir, { recordExpected = false, memoryCalls = 0, deterministicProfile = false } = {}) {
  const absDir = path.resolve(workloadDir);
  const relDir = path.relative(REPO_ROOT, absDir);
  const tier = inferTier(absDir);
  const wasmPath = path.join(absDir, 'out.wasm');
  const metaPath = path.join(absDir, 'meta.json');

  if (!fs.existsSync(metaPath)) return { ok: false, id: relDir, error: 'missing meta.json' };
  if (!fs.existsSync(wasmPath)) return { ok: false, id: relDir, error: 'missing out.wasm (run just build)' };

  let meta;
  try {
    meta = JSON.parse(fs.readFileSync(metaPath, 'utf8'));
  } catch (e) {
    return { ok: false, id: relDir, error: `invalid meta.json: ${e.message}` };
  }

  const exportName = meta.export || 'benchmark';
  const args = meta.args || [];

  if (meta.abi !== 'core' || meta.imports !== 'none') {
    return { ok: false, id: relDir, tier, error: 'metadata must declare abi: core and imports: none' };
  }

  function fail(error) { return { ok: false, id: relDir, tier, error }; }

  const version = Number(tier.slice(1));
  const validate = level => runCheck('wasm-tools', ['validate', `--features=wasm${level}`, wasmPath]);
  const current = await validate(version);
  if (!current.ok) return fail(`wasm${version} validation: ${current.stderr.trim()}`);
  if (version > 1) {
    const prior = await validate(version - 1);
    if (prior.ok || !prior.exited) return fail(`did not establish rejection by wasm${version - 1}: ${prior.stderr.trim()}`);
  }

  const bytes = fs.readFileSync(wasmPath);
  let oracle;
  try {
    if ('minimum_code_bytes' in meta) {
      const minimum = meta.minimum_code_bytes;
      if (!Number.isSafeInteger(minimum) || minimum < 1) {
        return fail('minimum_code_bytes must be a positive integer');
      }
      const codeBytes = coreSections(bytes).find(section => section.id === 10)?.data.length ?? 0;
      if (codeBytes < minimum) {
        return fail(`code section has ${codeBytes} bytes, expected at least ${minimum}`);
      }
    }
    validateArgs(args);
    oracle = await runOracles(wasmPath, bytes, tier, exportName, args, memoryCalls, deterministicProfile);
  } catch (error) {
    return fail(error.message);
  }

  // 5. Expected checksum verification or recording
  if (recordExpected) {
    meta.expected = [oracle.checksum];
    fs.writeFileSync(metaPath, JSON.stringify(meta, null, 2) + '\n');
  } else {
    const exp = Array.isArray(meta.expected) ? String(meta.expected[0] ?? '') : '';
    if (!exp) {
      return { ok: false, id: relDir, error: `meta.json missing expected checksum (got ${oracle.checksum} on both V8 & Wasmtime)` };
    }
    if (exp !== oracle.checksum) {
      return { ok: false, id: relDir, error: `checksum mismatch: expected=${exp}, actual=${oracle.checksum}` };
    }
  }

  return { ok: true, id: relDir, tier, ...oracle, bytes: bytes.length,
    sha256: createHash('sha256').update(bytes).digest('hex'),
    backend: meta.backend_family, compiler: meta.compiler };
}

async function runPool(items, concurrency, worker) {
  const results = new Array(items.length);
  let idx = 0;
  const runners = Array.from({ length: Math.min(concurrency, items.length) }, async () => {
    while (true) {
      const i = idx++;
      if (i >= items.length) break;
      results[i] = await worker(items[i], i);
    }
  });
  await Promise.all(runners);
  return results;
}

async function writeReport(file, results, { memoryCalls, all, deterministicProfile }) {
  const versions = Object.fromEntries(await Promise.all(['d8', 'wasmtime', 'wasm-tools'].map(async tool => {
    const result = await runCheck(tool === 'd8' ? D8 : tool, ['--version']);
    return [tool, result.ok ? (result.stdout || result.stderr).trim() : null];
  })));
  const stats = rs => ({ passed: rs.filter(r => r.ok).length, failed: rs.filter(r => !r.ok).length });
  const compilerDeclarations = {};
  const inventory = createHash('sha256');
  for (const r of results) {
    if (r.ok) {
      inventory.update(`${r.id}\0${r.sha256}\0${r.checksum}\n`);
      const entries = compilerDeclarations[r.backend ?? 'unknown'] ??= {};
      entries[r.compiler ?? 'unknown'] = (entries[r.compiler ?? 'unknown'] ?? 0) + 1;
    }
  }
  const report = {
    schema: 1,
    scope: all ? 'all' : 'selection',
    platform: `${process.platform}-${process.arch}`,
    tools: versions,
    ...(deterministicProfile && { wasmtime_deterministic_profile: true }),
    calls_per_instance: memoryCalls ? 4 + memoryCalls : 2,
    memory_probe: memoryCalls ? { warmup_calls: 4, measured_calls: memoryCalls,
      modules_with_memory: results.filter(r => r.ok && r.memories > 0).length } : null,
    total: stats(results),
    tiers: Object.fromEntries(['v1', 'v2', 'v3'].map(tier => [tier, stats(results.filter(r => r.id.startsWith(tier + '/')))])),
    passed_inventory_sha256: inventory.digest('hex'),
    compiler_declarations: compilerDeclarations,
    failures: results.filter(r => !r.ok),
  };
  fs.writeFileSync(file, JSON.stringify(report, null, 2) + '\n');
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const argv = process.argv.slice(2);
  let recordExpected = false;
  let deterministicProfile = false;
  let quiet = false;
  let report;
  let memoryCalls = 0;
  let concurrency = Math.max(2, Math.min(os.cpus().length, 10));
  const targets = [];

  function integer(value, min, max) {
    if (!/^\d+$/.test(value) || Number(value) < min || Number(value) > max) throw new Error(`Invalid count: ${value}`);
    return Number(value);
  }

  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--record-expected') recordExpected = true;
    else if (a === '--deterministic-profile') deterministicProfile = true;
    else if (a === '--quiet' || a === '-q') quiet = true;
    else if (a === '--report') report = 'verification-report.json';
    else if (a.startsWith('--report=')) report = a.slice('--report='.length);
    else if (a === '--memory-stability') memoryCalls = 16;
    else if (a.startsWith('--memory-stability=')) memoryCalls = integer(a.slice('--memory-stability='.length), 2, 256);
    else if (a === '--targets-file') {
      const file = argv[++i];
      if (!file) throw new Error('--targets-file requires a path');
      const paths = fs.readFileSync(file, 'utf8').split(/\r?\n/).filter(Boolean);
      if (paths.length === 0) throw new Error(`No workload paths in ${file}`);
      for (const directory of paths) {
        if (!fs.statSync(directory, { throwIfNoEntry: false })?.isDirectory()) {
          throw new Error(`${file} references a missing workload directory: ${directory}`);
        }
        targets.push(directory);
      }
    } else if (a === '-j') concurrency = integer(argv[++i], 1, 256);
    else if (/^-j\d+$/.test(a)) concurrency = integer(a.slice(2), 1, 256);
    else if (a.startsWith('-') && a !== '--all') throw new Error(`Unknown option: ${a}`);
    else targets.push(a);
  }
  if (targets.length === 0) targets.push('--all');

  const dirs = discoverWorkloads(targets);
  if (dirs.length === 0) throw new Error(`No workloads found for ${targets.join(' ')}`);

  const t0 = Date.now();
  const results = await runPool(dirs, concurrency, async (dir) => {
    const r = await verifyWorkload(dir, { recordExpected, memoryCalls, deterministicProfile });
    if (!r.ok) console.error(`FAIL  ${r.id}  ${r.error}`);
    else if (!quiet) console.log(`PASS  ${r.id}  [${r.kind}=${r.checksum}]  (${r.bytes} B)`);
    return r;
  });
  const passed = results.filter(r => r.ok).length;
  const failed = results.length - passed;
  const elapsed = ((Date.now() - t0) / 1000).toFixed(2);
  console.log(`\nVerified ${results.length} workloads in ${elapsed}s: ${passed} passed, ${failed} failed.`);
  if (report) await writeReport(report, results, { memoryCalls, all: targets.includes('--all'), deterministicProfile });
  if (failed) process.exitCode = 1;
}
