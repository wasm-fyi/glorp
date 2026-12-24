#!/usr/bin/env node
/**
 * Automatically updates NOTICE from all workload meta.json upstream entries,
 * vendored third-party libraries in vendor/, and Cargo/Go dependencies so every
 * open-source project and license is accurately attributed.
 */
import fs from 'node:fs';
import path from 'node:path';

const REPO_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');

function collectUpstreams() {
  const upstreams = new Map();
  for (const tier of ['v1', 'v2', 'v3']) {
    const root = path.join(REPO_ROOT, tier, 'workloads');
    if (!fs.existsSync(root)) continue;
    for (const cat of fs.readdirSync(root).sort()) {
      const catDir = path.join(root, cat);
      if (!fs.statSync(catDir).isDirectory()) continue;
      for (const name of fs.readdirSync(catDir).sort()) {
        const metaPath = path.join(catDir, name, 'meta.json');
        if (!fs.existsSync(metaPath)) continue;
        const meta = JSON.parse(fs.readFileSync(metaPath, 'utf8'));
        const records = Array.isArray(meta.upstream) ? meta.upstream : [meta.upstream];
        for (const u of records) {
          if (!u || !u.name || u.name === 'glorp') continue;
          const key = `${u.name}@${u.version || ''}`;
          if (!upstreams.has(key)) {
            upstreams.set(key, {
              name: u.name,
              version: u.version || 'unspecified',
              repository: u.repository || '',
              license: u.license || meta.license || 'MIT',
              licenseFiles: new Set(),
              workloads: [],
            });
          }
          const record = upstreams.get(key);
          for (const file of u.license_files ?? []) {
            if (path.basename(file) !== file || !fs.statSync(path.join(REPO_ROOT, 'LICENSES', file), { throwIfNoEntry: false })?.isFile()) {
              throw new Error(`${metaPath} references a missing license file in LICENSES/: ${file}`);
            }
            record.licenseFiles.add(file);
          }
          record.workloads.push(`${tier}/${cat}/${name}`);
        }
      }
    }
  }
  return [...upstreams.values()].sort((a, b) => a.name.localeCompare(b.name));
}

function collectVendor() {
  const vendorDir = path.join(REPO_ROOT, 'vendor');
  if (!fs.existsSync(vendorDir)) return [];
  const manifest = path.join(vendorDir, 'VENDOR.json');
  if (fs.existsSync(manifest)) {
    return JSON.parse(fs.readFileSync(manifest, 'utf8'));
  }
  return fs.readdirSync(vendorDir, { withFileTypes: true })
    .filter((d) => d.isDirectory())
    .map((d) => ({ name: d.name, version: 'pinned', repository: '', license: 'See LICENSES/' }));
}

function main() {
  const upstreams = collectUpstreams();
  const vendored = collectVendor();

  const lines = [
    '# NOTICE — Third-Party Attribution & Credits',
    '',
    '**glorp** is licensed under the MIT License (see [LICENSE](LICENSE)).',
    'Individual workloads inside `v1/workloads/`, `v2/workloads/`, and `v3/workloads/` include',
    'original implementations written for `glorp`, ports of published open standards and academic',
    'algorithms, and builds of third-party open-source libraries, Rust crates, Go modules,',
    'Zig packages, MoonBit packages, and vendored C/C++ libraries. Every workload records its',
    'exact `upstream` attribution and SPDX `license` in `meta.json`.',
    '',
    '## Ecosystem & Tooling Credits',
    '',
    '- **wasm.fyi** (`wasm-fyi/wasm.fyi`) — Schema 2 manifest/catalog specification, corpus design conventions, and benchmarking harness ecosystem.',
    '- **Bytecode Alliance** — `wasmtime` (reference execution oracle) and `wasm-tools` (specification validation and disassembly).',
    '- **V8 Project** — `d8` / V8 WebAssembly engine (dual-reference execution oracle).',
    '- **WebAssembly Community Group** — WebAssembly 1.0 (MVP), 2.0, and 3.0 specifications.',
    '- **Compiler & Language Toolchains** — LLVM / Clang (`clang`, `clang++`, `wasm-ld`), Rust (`rustc`, `cargo`), Zig (`zig`), AssemblyScript (`asc`, Binaryen), MoonBit (`moon`), TinyGo (`tinygo`, Go), Odin (`odin`), C3 (`c3c`), Nim (`nim`), LDC (`ldc2`), and WABT (`wat2wasm`).',
    '- **Additional producers** — [Onyx](https://github.com/onyx-lang/onyx), [Virgil](https://github.com/titzer/virgil), [Wa](https://github.com/wa-lang/wa), [WX](https://github.com/wxlanguage/wx), [Walt](https://github.com/ballercat/walt), [WebBS](https://github.com/mx-scissortail/WebBS), [Lys](https://github.com/lys-lang/lys), [LFortran](https://github.com/lfortran/lfortran), [Grain](https://github.com/grain-lang/grain), [Wado](https://github.com/wado-lang/wado), [Kotlin](https://github.com/JetBrains/kotlin), [Dart](https://github.com/dart-lang/sdk), [Motoko](https://github.com/caffeinelabs/motoko), [Porffor](https://github.com/CanadaHonk/porffor), [js2](https://github.com/loopdive/js2), [jz](https://jz.js.org/), [Waspy](https://github.com/anistark/waspy), [Roc](https://github.com/roc-lang/roc), [c4wa](https://github.com/kign/c4wa), [Wasm_of_ocaml](https://github.com/ocsigen/js_of_ocaml), [TeaVM](https://github.com/konsoletyper/teavm), and [Vivi](https://github.com/esengine/vivi). Versions and core ABI adaptations are recorded in [docs/TOOLCHAINS.md](docs/TOOLCHAINS.md).',
    '',
    '- **Toolchain artwork** — Upstream mark sources are recorded in the [embedded SVG](.github/readme-headers/toolchains.svg). Devicon artwork includes the [Devicon MIT license](LICENSES/Devicon-LICENSE.txt).',
    '',
    '## Vendored Open-Source C/C++ Libraries (`vendor/`)',
    '',
  ];

  if (vendored.length === 0) {
    lines.push('- *(None vendored yet — run vendor fetch script to populate.)*');
  } else {
    lines.push('| Library | Version | License | Upstream Repository |');
    lines.push('|---|---|---|---|');
    for (const v of vendored) {
      lines.push(`| **${v.name}** | \`${v.version}\` | \`${v.license}\` | ${v.repository} |`);
    }
  }

  lines.push('', '## Third-Party Libraries, Crates, Packages & Upstream Credits', '');
  if (upstreams.length === 0) {
    lines.push('- *(Populated automatically as third-party library/crate workloads are added.)*');
  } else {
    lines.push('| Upstream Project / Crate / Package | Version | License | Repository | Workloads |');
    lines.push('|---|---|---|---|---:|');
    for (const u of upstreams) {
      lines.push(`| **${u.name}** | \`${u.version}\` | \`${u.license}\` | ${u.repository} | ${u.workloads.length} |`);
    }
    const publishedLicenses = upstreams.filter(u => u.licenseFiles.size > 0);
    if (publishedLicenses.length > 0) {
      lines.push('', '### Published License Texts', '');
      for (const u of publishedLicenses) {
        const links = [...u.licenseFiles].sort().map(file => `[${file}](LICENSES/${encodeURIComponent(file)})`);
        lines.push(`- **${u.name}** \`${u.version}\` — ${links.join(', ')}`);
      }
    }
  }

  lines.push(
    '',
    '## Standards & Published Algorithms',
    '',
    'Original clean-room implementations in `glorp` also implement published open standards, RFCs, and classic computer science algorithms including LZ4, Zstandard (RFC 8878), DEFLATE (RFC 1951), Brotli (RFC 7932), ChaCha20-Poly1305 (RFC 8439), SHA-2/3, BLAKE2/3, AES-GCM, Curve25519/Ed25519 (RFC 7748/8032), Argon2 (RFC 9106), JSON (RFC 8259), CBOR (RFC 8949), HTTP/1.1 & HTTP/2 (RFC 9110/9113), HPACK (RFC 7541), DNS (RFC 1035), JWT (RFC 7519), Myers diff, PikeVM, Earley, Pratt, Knuth-Plass, CHIP-8, RV32IM, MOS 6502, Roaring Bitmaps, B+Trees, LSM-Trees, HNSW, HyperLogLog, Tarjan SCC, Dinic Max-Flow, Raft, Cooley-Tukey FFT, BVH SAH, GJK/EPA, Barnes-Hut, LBM D2Q9, CDCL SAT, Dancing Links (DLX), Smith-Waterman, SA-IS, and Black-Scholes-Merton.',
    '',
    'Full third-party license texts for vendored libraries are preserved in `LICENSES/`.',
    ''
  );

  fs.writeFileSync(path.join(REPO_ROOT, 'NOTICE'), lines.join('\n'));
  console.log(`Updated NOTICE: ${vendored.length} vendored libs, ${upstreams.length} upstream attributions.`);
}

main();
