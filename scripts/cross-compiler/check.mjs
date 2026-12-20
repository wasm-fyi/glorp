#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../..', import.meta.url));
const model = fileURLToPath(new URL('./reference.py', import.meta.url));
const expected = JSON.parse(execFileSync('python3', ['-B', model], { encoding: 'utf8' }));
const operational = JSON.parse(fs.readFileSync(new URL('./operational-references.json', import.meta.url), 'utf8'));
for (const [group, project] of Object.entries(operational)) {
  const location = typeof project === 'string' && /^v[123]\/workloads\/[a-z0-9-]+\/([a-z0-9-]+)$/.exec(project);
  if (!location || !/^[a-z0-9-]+$/.test(group) || !location[1].startsWith(`${group}-`) || Object.hasOwn(expected, group)) {
    throw new Error(`Invalid operational reference registration for ${group}`);
  }
  const reference = fileURLToPath(new URL(`../../${project}/src/reference.py`, import.meta.url));
  const result = execFileSync('python3', ['-B', reference], { encoding: 'utf8', timeout: 30_000 }).trim();
  const source = JSON.parse(fs.readFileSync(new URL(`../../${project}/meta.json`, import.meta.url), 'utf8'));
  if (!/^\d+$/.test(result) || source.expected?.[0] !== result) {
    throw new Error(`${project} does not match its independent result model`);
  }
  expected[group] = result;
}
const families = new Map(Object.keys(expected).map(group => [group, new Set()]));
let count = 0;
for (const file of fs.globSync('v[123]/workloads/*/*/meta.json', { cwd: root })) {
  const meta = JSON.parse(fs.readFileSync(path.join(root, file), 'utf8'));
  const group = meta.cross_compiler_group;
  if (!group && file.split(path.sep)[2] !== 'cross-compiler') continue;
  if (meta.provenance !== 'cross-compiler' || !families.has(group) || meta.expected?.[0] !== expected[group]) {
    throw new Error(`${file} does not match its independent result model`);
  }
  families.get(group).add(meta.backend_family);
  count++;
}

for (const [group, producers] of families) {
  if (producers.size < 2) throw new Error(`${group} has fewer than two producer families`);
}
console.log(`Checked ${count} workload declarations against ${families.size} independent reference models.`);
