#!/usr/bin/env node
/**
 * Generates wasm.fyi schema 2 manifest.json and catalog.json per tier (v1, v2, v3)
 * and combined at the repository root.
 */
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

const REPO_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');

const TIER_META = {
  v1: { wasm_version: '1.0', mvp_validated: true },
  v2: { wasm_version: '2.0', mvp_validated: false },
  v3: { wasm_version: '3.0', mvp_validated: false },
};

const CATEGORY_LABELS = {
  compression: 'Compression & Archiving',
  crypto: 'Cryptography & Hashing',
  serialization: 'Serialization & Wire Formats',
  parsing: 'Text, Parsing & Lexing',
  vm: 'Scripting & Bytecode VMs',
  compilers: 'Compilers, IR & Analyzers',
  emulators: 'CPU & Hardware Emulators',
  databases: 'Databases & Query Engines',
  indexing: 'Search, Indexing & Probabilistic Structures',
  image: 'Image Codecs & Processing',
  graphics2d: '2D Vector Graphics & Typography',
  rendering3d: '3D Rendering & Ray Tracing',
  geometry: 'Computational Geometry & Meshes',
  audio: 'Audio Synthesis & DSP',
  video: 'Video & Spectral Transforms',
  physics: 'Physics & Rigid/Soft Body Simulation',
  fluids: 'Fluid, Particle & Field Simulation',
  robotics: 'Robotics, Control & SLAM',
  linalg: 'Linear Algebra & Numerical Methods',
  scientific: 'Scientific Computing & Arbitrary Precision',
  ml: 'Machine Learning Inference',
  gameai: 'Game AI, Search & Procedural Generation',
  solvers: 'Constraint, SAT & Optimization Solvers',
  graphs: 'Graph Algorithms & Network Flow',
  networking: 'Networking, HTTP & Protocol Framing',
  edge: 'Web, Edge Routing & Policy Engines',
  bioinformatics: 'Bioinformatics & Genomics',
  finance: 'Quantitative Finance & Ledgers',
  'wasm-runtime': 'Wasm-Native, GC & Runtime Stress',
};

function sha256File(filePath) {
  const h = crypto.createHash('sha256');
  h.update(fs.readFileSync(filePath));
  return h.digest('hex');
}

function findPrimarySource(workloadDir, meta) {
  if (meta.source) return meta.source;
  const srcDir = path.join(workloadDir, 'src');
  if (!fs.existsSync(srcDir)) return 'src';
  const entries = fs.readdirSync(srcDir).sort();
  return entries.length > 0 ? path.join('src', entries[0]) : 'src';
}

function collectTier(tier) {
  const tierDir = path.join(REPO_ROOT, tier);
  const workloadsRoot = path.join(tierDir, 'workloads');
  const entries = [];
  if (!fs.existsSync(workloadsRoot)) return entries;

  const categories = fs.readdirSync(workloadsRoot, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => d.name)
    .sort();

  for (const cat of categories) {
    const catDir = path.join(workloadsRoot, cat);
    const names = fs.readdirSync(catDir, { withFileTypes: true })
      .filter((d) => d.isDirectory())
      .map((d) => d.name)
      .sort();

    for (const name of names) {
      const wDir = path.join(catDir, name);
      const metaPath = path.join(wDir, 'meta.json');
      const wasmPath = path.join(wDir, 'out.wasm');
      if (!fs.existsSync(metaPath) || !fs.existsSync(wasmPath)) continue;

      const meta = JSON.parse(fs.readFileSync(metaPath, 'utf8'));
      const stat = fs.statSync(wasmPath);
      const sha256 = sha256File(wasmPath);
      const id = `${cat}/${name}`;
      const relWasm = `workloads/${cat}/${name}/out.wasm`;
      const primarySrc = findPrimarySource(wDir, meta);
      const relSource = primarySrc.startsWith('workloads/')
        ? primarySrc
        : `workloads/${cat}/${name}/${primarySrc}`;

      const entry = {
        id,
        name,
        family: cat,
        kind: 'workload',
        category: meta.category || CATEGORY_LABELS[cat] || cat,
        description: meta.description,
        language: meta.language,
        compiler: meta.compiler,
        backend_family: meta.backend_family,
        backend_kind: meta.backend_kind,
        intermediate_representation: meta.intermediate_representation,
        runtime_model: meta.runtime_model,
        provenance: meta.provenance,
        ...(meta.additional_backend_families && { additional_backend_families: meta.additional_backend_families }),
        ...(meta.cross_compiler_group && { cross_compiler_group: meta.cross_compiler_group }),
        ...(meta.derived_from_workload && { derived_from_workload: meta.derived_from_workload }),
        ...(meta.minimum_code_bytes && { minimum_code_bytes: meta.minimum_code_bytes }),
        upstream: meta.upstream || {
          name: 'glorp',
          version: '1.0.0',
          repository: 'https://github.com/wasm-fyi/glorp',
          license: meta.license || 'MIT',
        },
        wasm_version: TIER_META[tier].wasm_version,
        features: Array.isArray(meta.features) ? meta.features : (tier === 'v1' ? ['mvp'] : []),
        abi: meta.abi || 'core',
        imports: meta.imports || 'none',
        wasm: relWasm,
        source: relSource,
        export: meta.export || 'benchmark',
        args: Array.isArray(meta.args) ? meta.args : [],
        expected: Array.isArray(meta.expected) ? meta.expected.map(String) : [],
        license: meta.license || 'MIT',
        bytes: stat.size,
        sha256,
      };
      entries.push(entry);
    }
  }
  return entries;
}

function writeTierManifests(tier, entries, nowIso) {
  const tierDir = path.join(REPO_ROOT, tier);
  fs.mkdirSync(tierDir, { recursive: true });
  const totalBytes = entries.reduce((a, e) => a + e.bytes, 0);
  const categories = [...new Set(entries.map((e) => e.family))].sort();

  const manifest = {
    schema: 2,
    wasm_version: TIER_META[tier].wasm_version,
    mvp_validated: TIER_META[tier].mvp_validated,
    generated_at: nowIso,
    count: entries.length,
    total_bytes: totalBytes,
    categories,
    workloads: entries,
  };
  const catalog = {
    schema: 2,
    workloads: entries.map((e) => ({ contractId: e.id, sha256: e.sha256 })),
  };

  fs.writeFileSync(path.join(tierDir, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
  fs.writeFileSync(path.join(tierDir, 'catalog.json'), JSON.stringify(catalog, null, 2) + '\n');
  return { count: entries.length, totalBytes, categories: categories.length };
}

function main() {
  const nowIso = new Date().toISOString();
  const combined = [];

  for (const tier of ['v1', 'v2', 'v3']) {
    const entries = collectTier(tier);
    const stats = writeTierManifests(tier, entries, nowIso);
    console.log(`${tier}: ${stats.count} workloads, ${stats.categories} categories, ${(stats.totalBytes / 1024).toFixed(1)} KiB`);
    for (const e of entries) {
      combined.push({
        ...e,
        id: `${tier}/${e.id}`,
        wasm: `${tier}/${e.wasm}`,
        source: `${tier}/${e.source}`,
      });
    }
  }

  const totalBytes = combined.reduce((a, e) => a + e.bytes, 0);
  const categories = [...new Set(combined.map((e) => e.family))].sort();
  const rootManifest = {
    schema: 2,
    wasm_version: '1.0+2.0+3.0',
    mvp_validated: false,
    generated_at: nowIso,
    count: combined.length,
    total_bytes: totalBytes,
    categories,
    workloads: combined,
  };
  const rootCatalog = {
    schema: 2,
    workloads: combined.map((e) => ({ contractId: e.id, sha256: e.sha256 })),
  };

  fs.writeFileSync(path.join(REPO_ROOT, 'manifest.json'), JSON.stringify(rootManifest, null, 2) + '\n');
  fs.writeFileSync(path.join(REPO_ROOT, 'catalog.json'), JSON.stringify(rootCatalog, null, 2) + '\n');
  console.log(`combined: ${combined.length} workloads, ${categories.length} categories, ${(totalBytes / 1024).toFixed(1)} KiB`);
}

main();
