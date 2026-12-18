#!/usr/bin/env node
/**
 * Parallel batch builder / cleaner / verifier across glorp workloads.
 * Usage:
 *   node scripts/build-all.mjs <build|clean|verify> [v1|v2|v3|--all|<path>] [-j N]
 */
import { execFile } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);
const REPO_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');

function discover(targets) {
  const found = [];
  const visit = (dir) => {
    if (!fs.existsSync(dir)) return;
    if (fs.existsSync(path.join(dir, 'meta.json')) && fs.existsSync(path.join(dir, 'justfile'))) {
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
      for (const tier of ['v1', 'v2', 'v3']) visit(path.join(REPO_ROOT, tier, 'workloads'));
    } else {
      const abs = path.resolve(t);
      if (fs.existsSync(path.join(abs, 'workloads'))) visit(path.join(abs, 'workloads'));
      else visit(abs);
    }
  }
  return [...new Set(found)].sort();
}

async function main() {
  const argv = process.argv.slice(2);
  const action = argv[0];
  if (!['build', 'clean', 'verify'].includes(action)) {
    console.error('Usage: node scripts/build-all.mjs <build|clean|verify> [targets...] [-j N]');
    process.exit(1);
  }
  let concurrency = Math.max(2, Math.min(os.cpus().length, 8));
  const targets = [];
  for (let i = 1; i < argv.length; i++) {
    if (argv[i] === '-j' && argv[i + 1]) concurrency = parseInt(argv[++i], 10) || concurrency;
    else if (argv[i].startsWith('-j')) concurrency = parseInt(argv[i].slice(2), 10) || concurrency;
    else targets.push(argv[i]);
  }
  if (targets.length === 0) targets.push('--all');

  const dirs = discover(targets);
  if (dirs.length === 0) {
    console.log('No workloads found.');
    return;
  }

  let ok = 0;
  let fail = 0;
  let idx = 0;
  const t0 = Date.now();

  await Promise.all(
    Array.from({ length: Math.min(concurrency, dirs.length) }, async () => {
      while (true) {
        const i = idx++;
        if (i >= dirs.length) break;
        const dir = dirs[i];
        const rel = path.relative(REPO_ROOT, dir);
        try {
          await execFileAsync('just', [action], { cwd: dir, maxBuffer: 16 * 1024 * 1024, timeout: 180000 });
          ok++;
          console.log(`OK    [${action}] ${rel}`);
        } catch (err) {
          fail++;
          console.error(`FAIL  [${action}] ${rel}\n${err.stderr || err.stdout || err.message}`);
        }
      }
    })
  );

  const elapsed = ((Date.now() - t0) / 1000).toFixed(2);
  console.log(`\n${action}: ${ok} succeeded, ${fail} failed in ${elapsed}s.`);
  if (fail > 0) process.exit(1);
}

main();
