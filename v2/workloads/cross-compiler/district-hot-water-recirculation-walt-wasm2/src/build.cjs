const fs = require('node:fs');
const { compile } = require('walt-compiler');
const source = fs.readFileSync('src/main.walt', 'utf8');
fs.writeFileSync('out.wasm', Buffer.from(compile(source).buffer()));
