#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('..', import.meta.url));
const baseline = 'a14d894a36d320cb9562e9eeb123c912c7ab626c';
const target = 3458;
const git = (...args) => execFileSync('git', args, { cwd: root, encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });
const read = file => JSON.parse(fs.readFileSync(path.join(root, file), 'utf8'));
const before = JSON.parse(git('show', `${baseline}:manifest.json`));
const changed = git('diff', '--name-only', '--diff-filter=CDMRTUXB', baseline, '--', 'v[123]/workloads');
if (changed) throw new Error(`Baseline workload files changed:\n${changed}`);

const tiers = ['v1', 'v2', 'v3'];
const existing = new Map(before.workloads.map(entry => [path.dirname(entry.wasm), entry]));
const hashes = new Map(before.workloads.map(entry => [entry.sha256, entry.wasm]));
const inventory = {};
for (const tier of tiers) {
  const languages = new Map();
  for (const entry of existing.values()) {
    if (entry.wasm.startsWith(`${tier}/`)) {
      const count = languages.get(entry.language) ?? { baseline: 0, added: 0 };
      count.baseline++;
      languages.set(entry.language, count);
    }
  }
  const complexity = {};
  const fixtures = new Set();
  const newWorkloads = [];
  for (const file of fs.globSync(`${tier}/workloads/*/*/meta.json`, { cwd: root })) {
    const directory = path.dirname(file);
    if (existing.has(directory)) continue;
    const meta = read(file);
    for (const name of ['justfile', 'out.wasm', meta.source]) {
      if (!name || !fs.statSync(path.join(root, directory, name), { throwIfNoEntry: false })?.isFile()) {
        throw new Error(`${directory} is missing ${name ?? 'its declared source'}`);
      }
    }
    const artifact = path.join(directory, 'out.wasm');
    const sha256 = createHash('sha256').update(fs.readFileSync(path.join(root, artifact))).digest('hex');
    if (hashes.has(sha256)) throw new Error(`Identical Wasm artifacts: ${artifact}, ${hashes.get(sha256)}`);
    hashes.set(sha256, artifact);
    const count = languages.get(meta.language) ?? { baseline: 0, added: 0 };
    count.added++;
    languages.set(meta.language, count);
    const level = meta.complexity ?? 'unspecified';
    complexity[level] = (complexity[level] ?? 0) + 1;
    const fixture = meta.cross_compiler_group ?? meta.derived_from_workload ?? meta.name;
    fixtures.add(fixture);
    newWorkloads.push({ directory, fixture, language: meta.language, complexity: level, sha256 });
  }
  const originalCount = [...languages.values()].reduce((sum, count) => sum + count.baseline, 0);
  const count = originalCount + newWorkloads.length;
  if (count > target) throw new Error(`${tier} exceeds the requested workload count of ${target}`);

  // Project the original language mix to the final tier size. Allocate the
  // rounding remainder by fractional share to keep the projections additive.
  const shares = [...languages].filter(([, totals]) => totals.baseline > 0).map(([language, totals]) => {
    const weighted = totals.baseline * target;
    return { language, whole: Math.floor(weighted / originalCount), remainder: weighted % originalCount };
  });
  shares.sort((a, b) => b.remainder - a.remainder || a.language.localeCompare(b.language));
  const roundedSeats = target - shares.reduce((sum, share) => sum + share.whole, 0);
  const languageProjections = new Map(shares.map((share, i) => [share.language, share.whole + Number(i < roundedSeats)]));
  for (const [language, totals] of languages) {
    totals.projectedFromBaselineMix = languageProjections.get(language) ?? 0;
    totals.toDouble = Math.max(0, totals.baseline - totals.added);
    totals.toProjectedMix = totals.projectedFromBaselineMix - totals.baseline - totals.added;
  }
  inventory[tier] = {
    original: originalCount,
    count,
    toDouble: Math.max(0, originalCount * 2 - count),
    toTarget: target - count,
    languages: Object.fromEntries([...languages].sort()),
    complexity,
    distinctNewFixtures: fixtures.size,
    newWorkloads: newWorkloads.sort((a, b) => a.directory.localeCompare(b.directory)),
  };
}
console.log(JSON.stringify({ baseline, target, tiers: inventory }, null, 2));
