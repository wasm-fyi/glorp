#!/usr/bin/env node
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../..', import.meta.url));
const model = fileURLToPath(new URL('./reference.py', import.meta.url));
const expected = JSON.parse(execFileSync('python3', ['-B', model], { encoding: 'utf8' }));
const families = new Map(Object.keys(expected).map(group => [group, new Set()]));
const count = fs.globSync('v[123]/workloads/cross-compiler/*/meta.json', { cwd: root }).map(file => {
  const meta = JSON.parse(fs.readFileSync(new URL(`../../${file}`, import.meta.url), 'utf8'));
  const group = meta.cross_compiler_group;
  if (meta.provenance !== 'cross-compiler' || !families.has(group) || meta.expected?.[0] !== expected[group]) {
    throw new Error(`${file} does not match its independent result model`);
  }
  families.get(group).add(meta.backend_family);
  return file;
}).length;

for (const [group, producers] of families) {
  if (producers.size < 2) throw new Error(`${group} has fewer than two producer families`);
}
console.log(`Checked ${count} workload declarations against ${families.size} independent reference models.`);
