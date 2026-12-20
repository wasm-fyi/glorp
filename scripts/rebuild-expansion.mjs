#!/usr/bin/env node
import { execFile, execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs, promisify } from 'node:util';

const root = fileURLToPath(new URL('..', import.meta.url));
const run = promisify(execFile);
const { values: options } = parseArgs({
  options: {
    jobs: { type: 'string', short: 'j', default: '8' },
    report: { type: 'string' },
    'targets-file': { type: 'string' },
    baseline: { type: 'string' },
  },
});
const jobs = Number(options.jobs);
if (!Number.isSafeInteger(jobs) || jobs < 1) throw new Error('jobs must be a positive integer');

const inventoryArgs = ['scripts/tier-expansion-inventory.mjs'];
if (options.baseline) inventoryArgs.push('--baseline', options.baseline, '--no-tier-cap');
const ledger = JSON.parse(execFileSync(process.execPath, inventoryArgs, {
  cwd: root,
  encoding: 'utf8',
  maxBuffer: 32 * 1024 * 1024,
}));
const expansion = Object.values(ledger.tiers).flatMap(tier => tier.newWorkloads);
const targetsFile = options['targets-file'];
let workloads = expansion;
if (targetsFile) {
  const indexed = new Map(expansion.map(workload => [workload.directory, workload]));
  const entries = (await fs.readFile(targetsFile, 'utf8')).split(/\r?\n/).filter(Boolean);
  workloads = [...new Set(entries)].map(directory => {
    const entry = indexed.get(path.relative(root, path.resolve(directory)));
    if (!entry) throw new Error(`Unknown expansion workload in ${targetsFile}: ${directory}`);
    return entry;
  });
}
if (workloads.length === 0) throw new Error('No expansion workloads selected');
const scratch = path.join(root, 'build');
await fs.mkdir(scratch, { recursive: true });
const checkout = await fs.mkdtemp(path.join(scratch, 'verify-rebuild-'));
const results = [];
let next = 0;

try {
  for (const dir of ['shared', 'scripts', 'vendor']) {
    await fs.symlink(path.join(root, dir), path.join(checkout, dir), 'dir');
  }
  await Promise.all(Array.from({ length: Math.min(jobs, workloads.length) }, async () => {
    while (next < workloads.length) {
      const { directory, sha256 } = workloads[next++];
      const cwd = path.join(checkout, directory);
      const source = path.join(root, directory);
      try {
        const committed = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', directory],
          { cwd: root, encoding: 'utf8' }).split('\0').filter(Boolean);
        for (const file of committed) {
          if (file === path.join(directory, 'out.wasm')) continue;
          const relative = path.relative(source, path.join(root, file));
          const destination = path.join(cwd, relative);
          await fs.mkdir(path.dirname(destination), { recursive: true });
          await fs.copyFile(path.join(root, file), destination);
        }
        for (const target of ['clean', 'build']) await run('just', [target], { cwd, maxBuffer: 4 * 1024 * 1024 });
        const artifact = await fs.readFile(path.join(cwd, 'out.wasm'));
        if (createHash('sha256').update(artifact).digest('hex') !== sha256) {
          throw new Error('rebuilt artifact differs from checked-in out.wasm');
        }
        results.push({ directory, sha256, passed: true });
      } catch (error) {
        results.push({ directory, passed: false, error: error.stderr?.trim() || error.message });
      }
    }
  }));
} finally {
  await fs.rm(checkout, { recursive: true, force: true });
}

results.sort((a, b) => a.directory.localeCompare(b.directory));
const failed = results.filter(result => !result.passed);
for (const result of failed) console.error(`${result.directory}: ${result.error}`);
console.log(`Checked ${results.length} clean rebuilds: ${results.length - failed.length} passed, ${failed.length} failed.`);
if (options.report) {
  await fs.writeFile(options.report, JSON.stringify({ baseline: ledger.baseline, workloads: results }, null, 2) + '\n');
}
if (failed.length > 0) process.exitCode = 1;
