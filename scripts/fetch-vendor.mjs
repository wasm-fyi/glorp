#!/usr/bin/env node
/**
 * Fetches pinned, permissive-licensed real open-source C/C++ libraries into vendor/
 * and saves their upstream LICENSE files into LICENSES/ + metadata into vendor/VENDOR.json.
 * Every library here is MIT / BSD / Zlib / ISC / Apache-2.0 / Public Domain / Unlicense.
 */
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const REPO_ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..');
const VENDOR_DIR = path.join(REPO_ROOT, 'vendor');
const LICENSES_DIR = path.join(REPO_ROOT, 'LICENSES');

const LIBS = [
  { name: 'zlib', version: 'v1.3.1', license: 'Zlib', repo: 'https://github.com/madler/zlib.git', ref: 'v1.3.1', licenseFile: 'LICENSE' },
  { name: 'lz4', version: 'v1.10.0', license: 'BSD-2-Clause', repo: 'https://github.com/lz4/lz4.git', ref: 'v1.10.0', licenseFile: 'lib/LICENSE' },
  { name: 'miniz', version: '3.0.2', license: 'MIT', repo: 'https://github.com/richgel999/miniz.git', ref: '3.0.2', licenseFile: 'LICENSE' },
  { name: 'heatshrink', version: 'v0.4.1', license: 'ISC', repo: 'https://github.com/atomicobject/heatshrink.git', ref: 'v0.4.1', licenseFile: 'LICENSE' },
  { name: 'cJSON', version: 'v1.7.18', license: 'MIT', repo: 'https://github.com/DaveGamble/cJSON.git', ref: 'v1.7.18', licenseFile: 'LICENSE' },
  { name: 'yyjson', version: '0.10.0', license: 'MIT', repo: 'https://github.com/ibireme/yyjson.git', ref: '0.10.0', licenseFile: 'LICENSE' },
  { name: 'cmark', version: '0.31.1', license: 'BSD-2-Clause', repo: 'https://github.com/commonmark/cmark.git', ref: '0.31.1', licenseFile: 'COPYING' },
  { name: 'md4c', version: 'release-0.5.2', license: 'MIT', repo: 'https://github.com/mity/md4c.git', ref: 'release-0.5.2', licenseFile: 'LICENSE.md' },
  { name: 'pugixml', version: 'v1.14', license: 'MIT', repo: 'https://github.com/zeux/pugixml.git', ref: 'v1.14', licenseFile: 'LICENSE.md' },
  { name: 'tinyxml2', version: '10.0.0', license: 'Zlib', repo: 'https://github.com/leethomason/tinyxml2.git', ref: '10.0.0', licenseFile: 'LICENSE.txt' },
  { name: 'mpack', version: 'v1.1.1', license: 'MIT', repo: 'https://github.com/ludocode/mpack.git', ref: 'v1.1.1', licenseFile: 'LICENSE' },
  { name: 'stb', version: 'master', license: 'MIT OR Unlicense', repo: 'https://github.com/nothings/stb.git', ref: 'master', licenseFile: 'LICENSE' },
  { name: 'lodepng', version: 'master', license: 'Zlib', repo: 'https://github.com/lvandeve/lodepng.git', ref: 'master', licenseFile: 'LICENSE' },
  { name: 'qoi', version: 'master', license: 'MIT', repo: 'https://github.com/phoboslab/qoi.git', ref: 'master', licenseFile: 'LICENSE' },
  { name: 'dr_libs', version: 'master', license: 'MIT-0 OR Unlicense', repo: 'https://github.com/mackron/dr_libs.git', ref: 'master', licenseFile: 'LICENSE' },
  { name: 'kissfft', version: '131.1.0', license: 'BSD-3-Clause', repo: 'https://github.com/mborgerding/kissfft.git', ref: '131.1.0', licenseFile: 'LICENSES/BSD-3-Clause' },
  { name: 'monocypher', version: '4.0.2', license: 'BSD-2-Clause OR CC0-1.0', repo: 'https://github.com/LoupVaillant/Monocypher.git', ref: '4.0.2', licenseFile: 'LICENCE.md' },
  { name: 'BLAKE3', version: '1.5.5', license: 'Apache-2.0 OR CC0-1.0', repo: 'https://github.com/BLAKE3-team/BLAKE3.git', ref: '1.5.5', licenseFile: 'LICENSE_A2' },
  { name: 'xxHash', version: 'v0.8.2', license: 'BSD-2-Clause', repo: 'https://github.com/Cyan4973/xxHash.git', ref: 'v0.8.2', licenseFile: 'LICENSE' },
  { name: 'tiny-AES-c', version: 'master', license: 'Unlicense', repo: 'https://github.com/kokke/tiny-AES-c.git', ref: 'master', licenseFile: 'unlicense.txt' },
  { name: 'libtommath', version: 'v1.3.0', license: 'Unlicense', repo: 'https://github.com/libtom/libtommath.git', ref: 'v1.3.0', licenseFile: 'LICENSE' },
  { name: 'earcut.hpp', version: 'v2.2.4', license: 'ISC', repo: 'https://github.com/mapbox/earcut.hpp.git', ref: 'v2.2.4', licenseFile: 'LICENSE' },
  { name: 'meshoptimizer', version: 'v0.21', license: 'MIT', repo: 'https://github.com/zeux/meshoptimizer.git', ref: 'v0.21', licenseFile: 'LICENSE.md' },
  { name: 'tinyexpr', version: 'master', license: 'Zlib', repo: 'https://github.com/codeplea/tinyexpr.git', ref: 'master', licenseFile: 'LICENSE' },
  { name: 'picohttpparser', version: 'master', license: 'MIT', repo: 'https://github.com/h2o/picohttpparser.git', ref: 'master', licenseFile: 'README.md' },
  { name: 'lua', version: 'v5.4.7', license: 'MIT', repo: 'https://github.com/lua/lua.git', ref: 'v5.4.7', licenseFile: 'lua.h' },
  { name: 'wren', version: '0.4.0', license: 'MIT', repo: 'https://github.com/wren-lang/wren.git', ref: '0.4.0', licenseFile: 'LICENSE' },
  { name: 'zstd', version: 'v1.5.7', license: 'BSD-3-Clause', repo: 'https://github.com/facebook/zstd.git', ref: 'v1.5.7', licenseFile: 'LICENSE' },
  { name: 'brotli', version: 'v1.1.0', license: 'MIT', repo: 'https://github.com/google/brotli.git', ref: 'v1.1.0', licenseFile: 'LICENSE' },
  { name: 'snappy', version: '1.2.1', license: 'BSD-3-Clause', repo: 'https://github.com/google/snappy.git', ref: '1.2.1', licenseFile: 'COPYING' },
];

fs.mkdirSync(VENDOR_DIR, { recursive: true });
fs.mkdirSync(LICENSES_DIR, { recursive: true });

const succeeded = [];
for (const lib of LIBS) {
  const dest = path.join(VENDOR_DIR, lib.name);
  if (!fs.existsSync(dest)) {
    console.log(`Fetching ${lib.name} (${lib.version})...`);
    try {
      execFileSync('git', ['clone', '--depth', '1', '--branch', lib.ref, lib.repo, dest], {
        stdio: ['ignore', 'ignore', 'pipe'],
        timeout: 60000,
      });
      // Strip .git and large test/doc dirs to keep repo clean
      fs.rmSync(path.join(dest, '.git'), { recursive: true, force: true });
      for (const bloat of ['tests', 'test', 'doc', 'docs', 'examples', 'fuzz', 'fuzzing', 'bench', 'benchmarks', '.github']) {
        const bp = path.join(dest, bloat);
        if (fs.existsSync(bp)) fs.rmSync(bp, { recursive: true, force: true });
      }
    } catch (e) {
      console.error(`WARN: failed to fetch ${lib.name}: ${e.message}`);
      continue;
    }
  }
  const licSrc = path.join(dest, lib.licenseFile);
  if (fs.existsSync(licSrc)) {
    fs.copyFileSync(licSrc, path.join(LICENSES_DIR, `${lib.name}-LICENSE.txt`));
  }
  succeeded.push({
    name: lib.name,
    version: lib.version,
    license: lib.license,
    repository: lib.repo.replace(/\.git$/, ''),
  });
}

fs.writeFileSync(path.join(VENDOR_DIR, 'VENDOR.json'), JSON.stringify(succeeded, null, 2) + '\n');
console.log(`Vendored ${succeeded.length}/${LIBS.length} libraries into vendor/ and LICENSES/.`);
