#!/usr/bin/env node
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
const tiers = ['v1', 'v2', 'v3'];
const baseline = '0531a072b7e30bca6a6c034e005cfead71f88bcd';
const toolVersions = {
  d8: 'V8 version 16.2.67',
  wasmtime: 'wasmtime 46.0.1 (823d1b8f2 2026-06-24)',
  'wasm-tools': 'wasm-tools 1.260.0',
};

function json(file) {
  return JSON.parse(fs.readFileSync(path.join(root, file), 'utf8'));
}

function indexManifest(manifest) {
  const modules = new Map();
  for (const entry of manifest.workloads) {
    const directory = path.dirname(entry.wasm);
    assert.equal(entry.wasm, directory + '/out.wasm');
    assert(!modules.has(directory), `Duplicate manifest workload ${directory}`);
    modules.set(directory, entry);
  }
  assert.equal(manifest.count, modules.size);
  return modules;
}

function inventoryDigest(workloads) {
  const digest = createHash('sha256');
  for (const directory of [...workloads.keys()].sort()) {
    const module = workloads.get(directory);
    digest.update(`${directory}\0${module.sha256}\0${module.expected[0]}\n`);
  }
  return digest.digest('hex');
}

function git(...args) {
  return execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });
}

const report = json('producer-expansion-report.json');
assert.equal(report.baseline, baseline);
const original = indexManifest(JSON.parse(git('show', `${baseline}:manifest.json`)));
const corrections = json('published-corrections.json');
assert.equal(corrections.schema, 1);
assert.deepEqual(corrections.linux_memory, {
  ...corrections.memory,
  platform: 'linux-x64',
  tools: { ...toolVersions, 'wasm-tools': 'wasm-tools 1.260.0 (3c92a0566 2026-09-30)' },
}, 'Corrected workload evidence differs between macOS ARM64 and Linux x86-64');
const correctedDirectories = new Set(corrections.rebuilds.map(({ directory }) => directory));
const modified = git('diff', '--name-only', '--diff-filter=CDMRTUXB', baseline, '--',
  ...tiers.map(tier => tier + '/workloads')).trim().split('\n').filter(Boolean);
assert.deepEqual(new Set(modified), new Set(Object.keys(corrections.files)), 'Unlisted changes to published workload files');
for (const directory of correctedDirectories) {
  assert(original.has(directory) && Object.hasOwn(corrections.files, `${directory}/out.wasm`),
    `Missing baseline artifact correction for ${directory}`);
}
for (const [file, checksum] of Object.entries(corrections.files)) {
  assert(correctedDirectories.has(file.split('/').slice(0, 4).join('/')), `Unrecognized correction file ${file}`);
  const fileHash = createHash('sha256').update(fs.readFileSync(path.join(root, file))).digest('hex');
  assert.equal(fileHash, checksum, `Published correction hash mismatch for ${file}`);
}
const current = indexManifest(json('manifest.json'));
for (const [directory, entry] of original) {
  if (!correctedDirectories.has(directory)) {
    assert.deepEqual(current.get(directory), entry, `Published manifest entry changed for ${directory}`);
  }
}

const covered = json('coverage-report.json');
const verified = json('verification-report.json');
assert.equal(verified.scope, 'all');
assert.equal(verified.platform, 'darwin-arm64');
assert(verified.calls_per_instance >= 2);
assert.deepEqual(verified.tools, toolVersions);
assert.deepEqual(verified.total, { passed: current.size, failed: 0 });
assert.equal(verified.passed_inventory_sha256, inventoryDigest(current));
if (verified.correction_recheck) {
  const { full_run_inventory_sha256, rechecked_inventory_sha256, superseded_workloads } = verified.correction_recheck;
  const before = new Map(current);
  for (const directory of superseded_workloads) {
    assert(correctedDirectories.has(directory), `Unrecorded superseded artifact: ${directory}`);
    before.set(directory, original.get(directory));
  }
  assert.equal(full_run_inventory_sha256, inventoryDigest(before));
  assert.equal(rechecked_inventory_sha256,
    inventoryDigest(new Map([...current].filter(([directory]) => correctedDirectories.has(directory)))));
}

const linux = corrections.linux_corpus;
assert.equal(linux.platform, 'linux-x64');
assert.deepEqual(linux.tools, corrections.linux_memory.tools);
const linuxRechecks = new Set(linux.full_run.failed_workloads);
for (const directory of linuxRechecks) {
  assert(correctedDirectories.has(directory), `Linux failure lacks a correction: ${directory}`);
}
assert.equal(linux.full_run.scope, 'all');
assert.equal(linux.rechecks.scope, 'selection');
assert.equal(linux.deterministic_relaxed_simd.scope, 'selection');
assert.deepEqual(linux.full_run.total, { passed: current.size - linuxRechecks.size, failed: linuxRechecks.size });
for (const [result, selection] of [
  [linux.full_run, new Map([...current].filter(([directory]) => !linuxRechecks.has(directory)))],
  [linux.rechecks, new Map([...current].filter(([directory]) => linuxRechecks.has(directory)))],
  [linux.deterministic_relaxed_simd, new Map([...current].filter(([, module]) => module.features.includes('relaxed-simd')))],
]) {
  assert(result.calls_per_instance >= 2);
  assert.equal(result.total.passed, selection.size);
  assert.equal(result.passed_inventory_sha256, inventoryDigest(selection));
}
assert.equal(linux.rechecks.total.failed + linux.deterministic_relaxed_simd.total.failed, 0);

const profiles = corrections.deterministic_profile;
for (const [result, tools, platform, tierPredicate] of [
  [profiles.macos_wasm1_wasm2, verified.tools, 'darwin-arm64', dir => !dir.startsWith('v3/')],
  [profiles.linux_wasm3, linux.tools, 'linux-x64', dir => dir.startsWith('v3/')],
]) {
  const selection = new Map([...current].filter(([directory]) => tierPredicate(directory)));
  assert.equal(result.platform, platform);
  assert.deepEqual(result.tools, tools);
  assert.deepEqual(result.total, { passed: selection.size, failed: 0 });
  assert.equal(result.passed_inventory_sha256, inventoryDigest(selection));
}

assert.equal(covered.overall.count, current.size);
for (const tier of tiers) {
  const selection = new Map([...current].filter(([directory]) => directory.startsWith(tier + '/')));
  const local = indexManifest(json(`${tier}/manifest.json`));
  assert.equal(local.size, selection.size, `Manifest count drift in ${tier}`);
  for (const [directory, entry] of local) {
    const normalized = { ...entry, id: `${tier}/${entry.id}`, wasm: `${tier}/${entry.wasm}` };
    if (entry.source) normalized.source = `${tier}/${entry.source}`;
    assert.deepEqual(normalized, selection.get(`${tier}/${directory}`), `Manifest drift in ${tier}/${directory}`);
  }
  assert.deepEqual(verified.tiers[tier], { passed: selection.size, failed: 0 });
  assert.equal(covered[tier].count, selection.size);
  for (const bucket of Object.values(covered[tier].coverage)) {
    assert.equal(bucket.hit, bucket.total, `Incomplete opcode coverage for ${tier}`);
  }
}

const registry = new Set();
for (const line of fs.readFileSync(path.join(root, 'workloads.jsonl'), 'utf8').trimEnd().split('\n')) {
  const entry = JSON.parse(line);
  const directory = `${entry.tier}/workloads/${entry.category}/${entry.name}`;
  assert(!registry.has(directory), `Duplicate workload registry entry ${directory}`);
  registry.add(directory);
}
assert.deepEqual(registry, new Set(current.keys()));

const attested = new Map([...current].filter(([directory]) =>
  !original.has(directory) || correctedDirectories.has(directory)));
const seen = new Set();
const artifactHashes = new Set([...original.values()].map(entry => entry.sha256));
for (const batch of [...report.batches, corrections]) {
  const { memory, rebuilds } = batch;
  assert.deepEqual(memory.tools, toolVersions);
  assert.equal(memory.scope, 'selection');
  assert.equal(memory.platform, verified.platform);
  assert.deepEqual(memory.total, { passed: rebuilds.length, failed: 0 });
  assert(memory.memory_probe.warmup_calls >= 4);
  assert(memory.memory_probe.measured_calls >= 16);
  assert.equal(memory.calls_per_instance, memory.memory_probe.warmup_calls + memory.memory_probe.measured_calls);
  const selection = new Map();
  for (const receipt of rebuilds) {
    const { directory, sha256 } = receipt;
    assert(!seen.has(directory), `Duplicate rebuild receipt for ${directory}`);
    const module = attested.get(directory);
    assert(module && receipt.passed && sha256 === module.sha256, `Invalid rebuild receipt for ${directory}`);
    const fileHash = createHash('sha256').update(fs.readFileSync(path.join(root, module.wasm))).digest('hex');
    assert.equal(fileHash, sha256, `Wasm bytes changed for ${directory}`);
    assert(!artifactHashes.has(fileHash), `Duplicate Wasm artifact for ${directory}`);
    artifactHashes.add(fileHash);
    selection.set(directory, module);
    seen.add(directory);
  }
  assert.equal(memory.passed_inventory_sha256, inventoryDigest(selection), 'Memory report inventory mismatch');
}
assert.deepEqual(seen, new Set(attested.keys()), 'Missing memory or clean rebuild evidence');
console.log(`Verified audit evidence for ${current.size} workloads, including ${original.size - correctedDirectories.size} unchanged baseline projects and ${attested.size} rebuild and memory receipts.`);
