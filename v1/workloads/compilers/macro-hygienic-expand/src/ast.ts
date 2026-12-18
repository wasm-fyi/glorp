import { emptyScopeSet, scopeSetFlip, scopeSetHash } from "./scopes";

export const NODE_NIL: i32 = 0;
export const NODE_INT: i32 = 1;
export const NODE_SYM: i32 = 2;
export const NODE_PAIR: i32 = 3;

export const MAX_NODES: i32 = 16384;
// Node layout: kind (i32), a (i32: val/symId/car), b (i32: scopeSetId/cdr) => 12 bytes
const NODE_STRIDE: usize = 12;
const NODE_MEM: usize = memory.data(MAX_NODES * NODE_STRIDE);

export const MAX_SYMS: i32 = 512;
export const MAX_SYM_BYTES: i32 = 8192;
const SYM_OFF_MEM: usize = memory.data(MAX_SYMS * 4);
const SYM_LEN_MEM: usize = memory.data(MAX_SYMS * 4);
const SYM_CHARS_MEM: usize = memory.data(MAX_SYM_BYTES);

let numNodes: i32 = 1; // Node 0 is canonical NIL
let numSyms: i32 = 0;
let symCharsPos: i32 = 0;

// Well-known core symbol IDs
export let SYM_QUOTE: i32 = 0;
export let SYM_IF: i32 = 0;
export let SYM_BEGIN: i32 = 0;
export let SYM_LAMBDA: i32 = 0;
export let SYM_LET: i32 = 0;
export let SYM_DEFINE_SYNTAX: i32 = 0;
export let SYM_SYNTAX_RULES: i32 = 0;
export let SYM_ELLIPSIS: i32 = 0;
export let SYM_ADD: i32 = 0;
export let SYM_SUB: i32 = 0;
export let SYM_MUL: i32 = 0;
export let SYM_LT: i32 = 0;
export let SYM_EQ: i32 = 0;
export let SYM_UNDERSCORE: i32 = 0;

export function resetAst(): void {
  numNodes = 1;
  numSyms = 0;
  symCharsPos = 0;
  // Node 0 = NIL
  store<i32>(NODE_MEM + 0, NODE_NIL);
  store<i32>(NODE_MEM + 4, 0);
  store<i32>(NODE_MEM + 8, 0);

  SYM_QUOTE = internStatic("quote");
  SYM_IF = internStatic("if");
  SYM_BEGIN = internStatic("begin");
  SYM_LAMBDA = internStatic("lambda");
  SYM_LET = internStatic("let");
  SYM_DEFINE_SYNTAX = internStatic("define-syntax");
  SYM_SYNTAX_RULES = internStatic("syntax-rules");
  SYM_ELLIPSIS = internStatic("...");
  SYM_ADD = internStatic("+");
  SYM_SUB = internStatic("-");
  SYM_MUL = internStatic("*");
  SYM_LT = internStatic("<");
  SYM_EQ = internStatic("=");
  SYM_UNDERSCORE = internStatic("_");
}

export function internStatic(s: string): i32 {
  const n = s.length;
  for (let id: i32 = 0; id < numSyms; id++) {
    const slen = load<i32>(SYM_LEN_MEM + <usize>(id * 4));
    if (slen != n) continue;
    const soff = load<i32>(SYM_OFF_MEM + <usize>(id * 4));
    let match = true;
    for (let k: i32 = 0; k < n; k++) {
      if (load<u8>(SYM_CHARS_MEM + <usize>(soff + k)) != <u8>s.charCodeAt(k)) {
        match = false;
        break;
      }
    }
    if (match) return id;
  }
  if (numSyms >= MAX_SYMS || symCharsPos + n > MAX_SYM_BYTES) return 0;
  const id = numSyms++;
  store<i32>(SYM_OFF_MEM + <usize>(id * 4), symCharsPos);
  store<i32>(SYM_LEN_MEM + <usize>(id * 4), n);
  for (let k: i32 = 0; k < n; k++) {
    store<u8>(SYM_CHARS_MEM + <usize>(symCharsPos + k), <u8>s.charCodeAt(k));
  }
  symCharsPos += n;
  return id;
}

function internSlice(src: string, start: i32, end: i32): i32 {
  const n = end - start;
  for (let id: i32 = 0; id < numSyms; id++) {
    const slen = load<i32>(SYM_LEN_MEM + <usize>(id * 4));
    if (slen != n) continue;
    const soff = load<i32>(SYM_OFF_MEM + <usize>(id * 4));
    let match = true;
    for (let k: i32 = 0; k < n; k++) {
      if (load<u8>(SYM_CHARS_MEM + <usize>(soff + k)) != <u8>src.charCodeAt(start + k)) {
        match = false;
        break;
      }
    }
    if (match) return id;
  }
  if (numSyms >= MAX_SYMS || symCharsPos + n > MAX_SYM_BYTES) return 0;
  const id = numSyms++;
  store<i32>(SYM_OFF_MEM + <usize>(id * 4), symCharsPos);
  store<i32>(SYM_LEN_MEM + <usize>(id * 4), n);
  for (let k: i32 = 0; k < n; k++) {
    store<u8>(SYM_CHARS_MEM + <usize>(symCharsPos + k), <u8>src.charCodeAt(start + k));
  }
  symCharsPos += n;
  return id;
}

@inline
export function nodeKind(id: i32): i32 {
  return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE));
}

@inline
export function nodeA(id: i32): i32 {
  return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 4);
}

@inline
export function nodeB(id: i32): i32 {
  return load<i32>(NODE_MEM + <usize>(id * NODE_STRIDE) + 8);
}

export function mkInt(v: i32): i32 {
  if (numNodes >= MAX_NODES) return 0;
  const id = numNodes++;
  const p = NODE_MEM + <usize>(id * NODE_STRIDE);
  store<i32>(p + 0, NODE_INT);
  store<i32>(p + 4, v);
  store<i32>(p + 8, 0);
  return id;
}

export function mkSym(symId: i32, scopeSetId: i32): i32 {
  if (numNodes >= MAX_NODES) return 0;
  const id = numNodes++;
  const p = NODE_MEM + <usize>(id * NODE_STRIDE);
  store<i32>(p + 0, NODE_SYM);
  store<i32>(p + 4, symId);
  store<i32>(p + 8, scopeSetId);
  return id;
}

export function mkPair(car: i32, cdr: i32): i32 {
  if (numNodes >= MAX_NODES) return 0;
  const id = numNodes++;
  const p = NODE_MEM + <usize>(id * NODE_STRIDE);
  store<i32>(p + 0, NODE_PAIR);
  store<i32>(p + 4, car);
  store<i32>(p + 8, cdr);
  return id;
}

export function listReverse(head: i32): i32 {
  let rev: i32 = 0;
  let cur = head;
  while (nodeKind(cur) == NODE_PAIR) {
    rev = mkPair(nodeA(cur), rev);
    cur = nodeB(cur);
  }
  return rev;
}

export function listLen(head: i32): i32 {
  let n: i32 = 0;
  let cur = head;
  while (nodeKind(cur) == NODE_PAIR) {
    n++;
    cur = nodeB(cur);
  }
  return n;
}

export function flipScopeTree(node: i32, scope: i32): i32 {
  const k = nodeKind(node);
  if (k == NODE_SYM) {
    return mkSym(nodeA(node), scopeSetFlip(nodeB(node), scope));
  }
  if (k == NODE_PAIR) {
    return mkPair(flipScopeTree(nodeA(node), scope), flipScopeTree(nodeB(node), scope));
  }
  return node;
}

export function hashAst(node: i32, h: u64): u64 {
  const k = nodeKind(node);
  h ^= <u64>k;
  h *= 1099511628211;
  if (k == NODE_INT) {
    h ^= <u64><u32>nodeA(node);
    h *= 1099511628211;
  } else if (k == NODE_SYM) {
    h ^= <u64>nodeA(node);
    h *= 1099511628211;
    h ^= scopeSetHash(nodeB(node));
    h *= 1099511628211;
  } else if (k == NODE_PAIR) {
    h = hashAst(nodeA(node), h);
    h = hashAst(nodeB(node), h);
  }
  return h;
}

// Recursive descent S-expression parser over AS string
let parsePos: i32 = 0;

function skipWs(src: string): void {
  const len = src.length;
  while (parsePos < len) {
    const ch = src.charCodeAt(parsePos);
    if (ch == 32 || ch == 9 || ch == 10 || ch == 13) {
      parsePos++;
    } else if (ch == 59) { // ';' comment
      while (parsePos < len && src.charCodeAt(parsePos) != 10) parsePos++;
    } else {
      break;
    }
  }
}

function isDelim(ch: i32): bool {
  return ch == 32 || ch == 9 || ch == 10 || ch == 13 || ch == 40 || ch == 41 || ch == 59;
}

function parseForm(src: string): i32 {
  skipWs(src);
  if (parsePos >= src.length) return -1;
  const ch = src.charCodeAt(parsePos);
  if (ch == 40) { // '('
    parsePos++;
    let rev: i32 = 0;
    while (true) {
      skipWs(src);
      if (parsePos >= src.length) break;
      if (src.charCodeAt(parsePos) == 41) { // ')'
        parsePos++;
        break;
      }
      const elem = parseForm(src);
      if (elem < 0) break;
      rev = mkPair(elem, rev);
    }
    return listReverse(rev);
  }
  if (ch == 39) { // '\'' quote shorthand
    parsePos++;
    const inner = parseForm(src);
    return mkPair(mkSym(SYM_QUOTE, emptyScopeSet()), mkPair(inner, 0));
  }
  // Atom: int or symbol
  const start = parsePos;
  while (parsePos < src.length && !isDelim(src.charCodeAt(parsePos))) {
    parsePos++;
  }
  const end = parsePos;
  // Check integer
  let isNum = end > start;
  let i = start;
  let neg = false;
  if (i < end && src.charCodeAt(i) == 45) {
    neg = true;
    i++;
    if (i == end) isNum = false;
  }
  let val: i32 = 0;
  while (i < end) {
    const d = src.charCodeAt(i);
    if (d < 48 || d > 57) {
      isNum = false;
      break;
    }
    val = val * 10 + (d - 48);
    i++;
  }
  if (isNum) {
    return mkInt(neg ? -val : val);
  }
  return mkSym(internSlice(src, start, end), emptyScopeSet());
}

export function parseProgramForms(src: string): i32 {
  parsePos = 0;
  let rev: i32 = 0;
  while (true) {
    skipWs(src);
    if (parsePos >= src.length) break;
    const form = parseForm(src);
    if (form < 0) break;
    rev = mkPair(form, rev);
  }
  return listReverse(rev);
}
