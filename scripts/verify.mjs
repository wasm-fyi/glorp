#!/usr/bin/env node
/**
 * glorp strict tier validator & V8 + Wasmtime dual-oracle verifier.
 *
 * Usage:
 *   node scripts/verify.mjs <workload-dir | tier-dir | --all> [--record-expected] [-j N] [--quiet]
 *
 * Enforces:
 *   1. Strict Wasm version tier compliance:
 *      - v1: passes wasm-tools validate --features=wasm1
 *      - v2: passes --features=wasm2 AND rejects under --features=wasm1
 *      - v3: passes --features=wasm3 AND rejects under --features=wasm2
 *   2. Zero imports (pure core ABI, imports: "none").
 *   3. V8 (d8) single-instance double-invocation determinism.
 *   4. Wasmtime single-instance double-invocation determinism (via --preload harness).
 *   5. Exact bit-for-bit agreement between V8, Wasmtime, call #1, call #2, and meta.json expected.
 */
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const REPO_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');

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
      code: err.code ?? 1,
      stdout: err.stdout ?? '',
      stderr: err.stderr ?? err.message ?? '',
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

function formatArgsForD8(args) {
  return JSON.stringify(args || []);
}

async function runV8Oracle(wasmPath, exportName, args, tier) {
  const js = `
const bytes = readbuffer(${JSON.stringify(wasmPath)});
const mod = new WebAssembly.Module(bytes);
const imports = WebAssembly.Module.imports(mod);
if (imports.length !== 0) {
  print(JSON.stringify({ ok: false, error: "non-zero imports: " + JSON.stringify(imports) }));
  quit(1);
}
const inst = new WebAssembly.Instance(mod);
const fn = inst.exports[${JSON.stringify(exportName)}];
if (typeof fn !== "function") {
  print(JSON.stringify({ ok: false, error: "missing export function: " + ${JSON.stringify(exportName)} }));
  quit(1);
}
const rawArgs = ${formatArgsForD8(args)};
const callArgs = rawArgs.map(a => (typeof a === "object" && a !== null && a.type === "i64") ? BigInt(a.value) : a);
const r1 = fn(...callArgs);
const r2 = fn(...callArgs);
const kind = typeof r1 === "bigint" ? "i64" : (typeof r1 === "number" ? "i32" : typeof r1);
const norm = (v) => kind === "i64" ? BigInt.asUintN(64, v).toString() : (kind === "i32" ? (v >>> 0).toString() : String(v));
const s1 = norm(r1);
const s2 = norm(r2);
print(JSON.stringify({ ok: true, kind, call1: s1, call2: s2, idempotent: s1 === s2 }));
`;
  const d8Args = [];
  if (tier === 'v3') {
    // V8 15.3 enables Wasm 3.0 features by default; keep clean flags
  }
  d8Args.push('-e', js);
  const res = await runCheck('d8', d8Args, { timeout: 60000 });
  const lines = res.stdout.trim().split('\n').filter(Boolean);
  const last = lines[lines.length - 1] || '';
  try {
    const parsed = JSON.parse(last);
    if (!parsed.ok) return { ok: false, error: parsed.error || res.stderr || res.stdout };
    return parsed;
  } catch {
    return { ok: false, error: `d8 failed (rc=${res.code}): ${res.stderr || res.stdout}` };
  }
}

async function runWasmtimeOracle(wasmPath, exportName, args, retKind, tier) {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'glorp-wt-'));
  try {
    const paramDecls = (args || []).map((a) =>
      typeof a === 'object' && a !== null && a.type === 'i64' ? '(param i64)' : '(param i32)'
    ).join(' ');
    const argInstrs = (args || []).map((a) =>
      typeof a === 'object' && a !== null && a.type === 'i64'
        ? `(i64.const ${a.value})`
        : `(i32.const ${a})`
    ).join(' ');

    const wat = `(module
  (import "target" ${JSON.stringify(exportName)} (func $bench ${paramDecls} (result ${retKind})))
  (func (export "run_twice") (result ${retKind} ${retKind})
    (local $a ${retKind})
    (local $b ${retKind})
    (local.set $a (call $bench ${argInstrs}))
    (local.set $b (call $bench ${argInstrs}))
    (local.get $a)
    (local.get $b)
  )
)
`;
    const watPath = path.join(tmpDir, 'harness.wat');
    const harnessWasm = path.join(tmpDir, 'harness.wasm');
    fs.writeFileSync(watPath, wat);
    const parseRes = await runCheck('wasm-tools', ['parse', watPath, '-o', harnessWasm]);
    if (!parseRes.ok) {
      return { ok: false, error: `harness parse failed: ${parseRes.stderr}` };
    }

    const wtArgs = ['run'];
    if (tier === 'v1') {
      // multi-value needed only for the harness itself, target is already validated with wasm1
      wtArgs.push('-W', 'multi-value=y');
    } else if (tier === 'v2') {
      wtArgs.push('-W', 'multi-value=y,simd=y,bulk-memory=y,reference-types=y');
    } else {
      wtArgs.push(
        '-W',
        'multi-value=y,simd=y,relaxed-simd=y,bulk-memory=y,reference-types=y,function-references=y,gc=y,tail-call=y,exceptions=y,multi-memory=y,memory64=y,extended-const=y,branch-hinting=y'
      );
    }
    wtArgs.push('--preload', `target=${wasmPath}`, '--invoke', 'run_twice', harnessWasm);

    const res = await runCheck('wasmtime', wtArgs, { timeout: 60000 });
    if (!res.ok) {
      return { ok: false, error: `wasmtime failed (rc=${res.code}): ${res.stderr || res.stdout}` };
    }
    const vals = res.stdout
      .trim()
      .split(/\r?\n/)
      .map((s) => s.trim())
      .filter((s) => /^-?\d+$/.test(s));
    if (vals.length < 2) {
      return { ok: false, error: `unexpected wasmtime output: ${JSON.stringify(res.stdout)}` };
    }
    const bits = retKind === 'i64' ? 64 : 32;
    const call1 = BigInt.asUintN(bits, BigInt(vals[0])).toString();
    const call2 = BigInt.asUintN(bits, BigInt(vals[1])).toString();
    return { ok: true, kind: retKind, call1, call2, idempotent: call1 === call2 };
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

export async function verifyWorkload(workloadDir, { recordExpected = false } = {}) {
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

  // 1. Strict Wasm version tier validation
  if (tier === 'v1') {
    const v1 = await runCheck('wasm-tools', ['validate', '--features=wasm1', wasmPath]);
    if (!v1.ok) return { ok: false, id: relDir, error: `v1 wasm-tools validate --features=wasm1 failed: ${v1.stderr.trim()}` };
  } else if (tier === 'v2') {
    const v2 = await runCheck('wasm-tools', ['validate', '--features=wasm2', wasmPath]);
    if (!v2.ok) return { ok: false, id: relDir, error: `v2 wasm-tools validate --features=wasm2 failed: ${v2.stderr.trim()}` };
    const v1 = await runCheck('wasm-tools', ['validate', '--features=wasm1', wasmPath]);
    if (v1.ok) return { ok: false, id: relDir, error: 'v2 binary unexpectedly passed --features=wasm1 (must actively use Wasm 2.0 features!)' };
  } else if (tier === 'v3') {
    const v3 = await runCheck('wasm-tools', ['validate', '--features=wasm3', wasmPath]);
    if (!v3.ok) return { ok: false, id: relDir, error: `v3 wasm-tools validate --features=wasm3 failed: ${v3.stderr.trim()}` };
    const v2 = await runCheck('wasm-tools', ['validate', '--features=wasm2', wasmPath]);
    if (v2.ok) return { ok: false, id: relDir, error: 'v3 binary unexpectedly passed --features=wasm2 (must actively use Wasm 3.0 features!)' };
  }

  // 2. V8 (d8) oracle (also checks zero imports and export existence)
  const v8 = await runV8Oracle(wasmPath, exportName, args, tier);
  if (!v8.ok) return { ok: false, id: relDir, error: `V8 oracle: ${v8.error}` };
  if (v8.kind !== 'i32' && v8.kind !== 'i64') {
    return { ok: false, id: relDir, error: `export ${exportName} must return i32 or i64, got ${v8.kind}` };
  }
  if (!v8.idempotent) {
    return { ok: false, id: relDir, error: `V8 non-idempotent: call1=${v8.call1} vs call2=${v8.call2}` };
  }

  // 3. Wasmtime oracle (double invocation on same instance via --preload)
  const wt = await runWasmtimeOracle(wasmPath, exportName, args, v8.kind, tier);
  if (!wt.ok) return { ok: false, id: relDir, error: `Wasmtime oracle: ${wt.error}` };
  if (!wt.idempotent) {
    return { ok: false, id: relDir, error: `Wasmtime non-idempotent: call1=${wt.call1} vs call2=${wt.call2}` };
  }

  // 4. Dual-oracle bit-exact agreement
  if (v8.call1 !== wt.call1) {
    return { ok: false, id: relDir, error: `V8 vs Wasmtime MISMATCH: V8=${v8.call1} vs Wasmtime=${wt.call1}` };
  }

  // 5. Expected checksum verification or recording
  if (recordExpected) {
    meta.expected = [v8.call1];
    fs.writeFileSync(metaPath, JSON.stringify(meta, null, 2) + '\n');
  } else {
    const exp = Array.isArray(meta.expected) ? String(meta.expected[0] ?? '') : '';
    if (!exp) {
      return { ok: false, id: relDir, error: `meta.json missing expected checksum (got ${v8.call1} on both V8 & Wasmtime)` };
    }
    if (exp !== v8.call1) {
      return { ok: false, id: relDir, error: `checksum mismatch: expected=${exp}, actual=${v8.call1}` };
    }
  }

  const size = fs.statSync(wasmPath).size;
  return { ok: true, id: relDir, tier, checksum: v8.call1, kind: v8.kind, bytes: size };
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

if (import.meta.url === `file://${process.argv[1]}`) {
  const argv = process.argv.slice(2);
  let recordExpected = false;
  let quiet = false;
  let concurrency = Math.max(2, Math.min(os.cpus().length, 10));
  const targets = [];

  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--record-expected') recordExpected = true;
    else if (a === '--quiet' || a === '-q') quiet = true;
    else if (a === '-j' && argv[i + 1]) concurrency = parseInt(argv[++i], 10) || concurrency;
    else if (a.startsWith('-j')) concurrency = parseInt(a.slice(2), 10) || concurrency;
    else targets.push(a);
  }
  if (targets.length === 0) targets.push('--all');

  const dirs = discoverWorkloads(targets);
  if (dirs.length === 0) {
    console.error('No workloads found for targets:', targets.join(' '));
    process.exit(1);
  }

  const t0 = Date.now();
  let passed = 0;
  let failed = 0;
  const failures = [];

  await runPool(dirs, concurrency, async (dir) => {
    const r = await verifyWorkload(dir, { recordExpected });
    if (r.ok) {
      passed++;
      if (!quiet) {
        console.log(`PASS  ${r.id}  [${r.kind}=${r.checksum}]  (${r.bytes} B)`);
      }
    } else {
      failed++;
      failures.push(r);
      console.error(`FAIL  ${r.id}  ${r.error}`);
    }
  });

  const elapsed = ((Date.now() - t0) / 1000).toFixed(2);
  console.log(`\nVerified ${passed + failed} workloads in ${elapsed}s: ${passed} passed, ${failed} failed.`);
  if (failed > 0) {
    process.exit(1);
  }
}
