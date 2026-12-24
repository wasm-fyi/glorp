#!/usr/bin/env node
/**
 * glorp toolchain detector & canonical resolver.
 * Exports resolved tool paths and version strings so every build script
 * and justfile uses consistent, verified local binaries.
 */
import { execFileSync, execSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

function tryCmd(cmd, args = ['--version'], env = process.env) {
  try {
    const out = execFileSync(cmd, args, {
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
      env,
      timeout: 10000,
    }).trim();
    return out.split('\n')[0] || 'unknown';
  } catch {
    return null;
  }
}

function which(name, extraPaths = []) {
  for (const p of extraPaths) {
    if (p && fs.existsSync(p)) return p;
  }
  try {
    return execSync(`command -v ${name}`, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim() || null;
  } catch {
    return null;
  }
}

export function detectToolchains() {
  const home = os.homedir();
  const llvm22 = '/opt/homebrew/opt/llvm/bin';
  const llvm20 = '/opt/homebrew/opt/llvm@20/bin';
  const llvm18 = '/opt/homebrew/opt/llvm@18/bin';
  const go126 = path.join(home, '.gvm/gos/go1.26.0');
  let rustupBin = null;
  try {
    const r = execSync('rustup which rustc', { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
    if (r) rustupBin = path.dirname(r);
  } catch {}

  const clang22 = which('clang', [`${llvm22}/clang`]);
  const clangxx22 = which('clang++', [`${llvm22}/clang++`]);
  const clang20 = fs.existsSync(`${llvm20}/clang`) ? `${llvm20}/clang` : null;
  const clang18 = fs.existsSync(`${llvm18}/clang`) ? `${llvm18}/clang` : null;
  const wasmLd = which('wasm-ld', ['/opt/homebrew/bin/wasm-ld', `${llvm22}/wasm-ld`]);
  const rustc = rustupBin ? path.join(rustupBin, 'rustc') : which('rustc');
  const cargo = rustupBin ? path.join(rustupBin, 'cargo') : which('cargo');
  const zig = which('zig');
  const asc = which('asc');
  const moon = which('moon', [path.join(home, '.moon/bin/moon')]);
  const tinygo = which('tinygo');
  const odin = which('odin');
  const c3c = which('c3c');
  const nim = which('nim');
  const ldc2 = which('ldc2');
  const wasmTools = which('wasm-tools');
  const wasmOpt = which('wasm-opt');
  const wat2wasm = which('wat2wasm');
  const wasmtime = which('wasmtime');
  const d8 = which('d8');

  const tools = {
    clang: { path: clang22, version: clang22 ? tryCmd(clang22, ['--version']) : null },
    'clang++': { path: clangxx22, version: clangxx22 ? tryCmd(clangxx22, ['--version']) : null },
    'clang@20': { path: clang20, version: clang20 ? tryCmd(clang20, ['--version']) : null },
    'clang@18': { path: clang18, version: clang18 ? tryCmd(clang18, ['--version']) : null },
    'wasm-ld': { path: wasmLd, version: wasmLd ? tryCmd(wasmLd, ['--version']) : null },
    rustc: { path: rustc, version: rustc ? tryCmd(rustc, ['--version']) : null },
    cargo: { path: cargo, version: cargo ? tryCmd(cargo, ['--version']) : null },
    zig: { path: zig, version: zig ? tryCmd(zig, ['version']) : null },
    asc: { path: asc, version: asc ? tryCmd(asc, ['--version']) : null },
    moon: { path: moon, version: moon ? tryCmd(moon, ['version']) : null },
    tinygo: {
      path: tinygo,
      goroot: fs.existsSync(go126) ? go126 : null,
      version: tinygo ? tryCmd(tinygo, ['version']) : null,
    },
    odin: { path: odin, version: odin ? tryCmd(odin, ['version']) : null },
    c3c: { path: c3c, version: c3c ? tryCmd(c3c, ['--version']) : null },
    nim: { path: nim, version: nim ? tryCmd(nim, ['--version']) : null },
    ldc2: { path: ldc2, version: ldc2 ? tryCmd(ldc2, ['--version']) : null },
    'wasm-tools': { path: wasmTools, version: wasmTools ? tryCmd(wasmTools, ['--version']) : null },
    'wasm-opt': { path: wasmOpt, version: wasmOpt ? tryCmd(wasmOpt, ['--version']) : null },
    wat2wasm: { path: wat2wasm, version: wat2wasm ? tryCmd(wat2wasm, ['--version']) : null },
    wasmtime: { path: wasmtime, version: wasmtime ? tryCmd(wasmtime, ['--version']) : null },
    d8: { path: d8, version: d8 ? tryCmd(d8, ['-e', 'print("v8 " + version())']) : null },
  };
  const local = path.join(home, '.local/share/glorp-toolchains');
  const expanded = {
    onyx: ['onyx/bin/onyx', ['version']],
    v3c: ['virgil/bin/v3c', ['-version']],
    wa: ['wa/wa/bin/wa', ['-v']],
    wx: ['wx/wx', ['--version']],
    grain: ['grain/grain', ['--version']],
    wado: ['wado/wado-darwin-arm64/wado', ['--version']],
    dart: [null, ['--version']],
    moc: ['motoko/moc', ['--version']],
    'kotlinc-wasm': ['kotlin/kotlinc/bin/kotlinc-wasm', ['-version']],
    lfortran: ['lfortran/bin/lfortran', ['--version']],
    wasm_of_ocaml: ['opam/glorp/bin/wasm_of_ocaml', ['--version']],
    porf: ['porffor-direct/porf', ['--version']],
    js2wasm: ['js2/dist/cli.js', ['--version']],
    jz: ['jz/cli.js', ['--version']],
    waspy: ['waspy/target/release/waspy', ['--version']],
    roc: ['roc/roc-macos_apple_silicon-0.1.0/roc', ['--version']],
    'c4wa-compile': ['c4wa-bin/c4wa-compile-0.5/bin/c4wa-compile', ['--help']],
    vivi: ['vivi/target/release/vivi', ['--version']],
    lys: ['lys/dist/bin.js', ['--version']],
    mvn: ['maven/bin/mvn', ['--version']],
  };
  for (const [name, [fallback, args]] of Object.entries(expanded)) {
    const executable = which(name) ?? (fallback ? which(name, [path.join(local, fallback)]) : null);
    tools[name] = { path: executable, version: executable ? tryCmd(executable, args) : null };
  }
  return tools;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const json = process.argv.includes('--json');
  const tools = detectToolchains();
  if (json) {
    console.log(JSON.stringify(tools, null, 2));
  } else {
    console.log('glorp Toolchain Status:\n');
    for (const [name, info] of Object.entries(tools)) {
      const status = info.path ? 'OK     ' : 'MISSING';
      const ver = info.version ? `(${info.version})` : '';
      console.log(`  ${name.padEnd(12)} ${status} ${info.path || ''} ${ver}`);
    }
  }
}
