import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const upstream = process.env.WEBBS_COMPILER;
if (!upstream) throw new Error('Set WEBBS_COMPILER to the pinned WebBS compiler directory');
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'glorp-webbs-'));
try {
  for (const file of fs.readdirSync(upstream).filter(name => name.endsWith('.js'))) {
    const source = fs.readFileSync(path.join(upstream, file), 'utf8');
    fs.writeFileSync(path.join(temp, file), source.replaceAll('/WebBS/compiler/', './'));
  }
  fs.writeFileSync(path.join(temp, 'package.json'), '{"type":"module"}');
  const load = file => import(pathToFileURL(path.join(temp, file)));
  const { lexify } = await load('lexer.js');
  const { parse } = await load('parser.js');
  const { generateModule } = await load('moduleCodeGen.js');
  const source = fs.readFileSync('src/main.webbs', 'utf8');
  const ast = parse(lexify(source));
  fs.writeFileSync('out.wasm', Uint8Array.from(generateModule(ast).toByteArray()));
} finally {
  fs.rmSync(temp, { recursive: true, force: true });
}
