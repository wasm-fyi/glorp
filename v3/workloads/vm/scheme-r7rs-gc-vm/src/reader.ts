// R7RS Scheme S-Expression Lexer & Recursive-Descent Reader.
// Reads UTF-16 source strings directly into Scheme cons/symbol/fixnum/vector ASTs
// with zero AssemblyScript heap allocations.

import {
  SYM_QUOTE,
  VAL_EOF,
  VAL_FALSE,
  VAL_NIL,
  VAL_TRUE,
  allocPair,
  allocVector,
  internBytes,
  makeFixnum,
  makeSym,
  setCdr,
  vecSet,
} from "./heap";

const identBuf: usize = memory.data(128);
const vecTmpBuf: usize = memory.data(512 * 4);

let rSrc: string = "";
let rPos: i32 = 0;
let rLen: i32 = 0;

function isWs(c: i32): bool {
  return c == 32 || c == 9 || c == 10 || c == 13;
}

function isDelim(c: i32): bool {
  return isWs(c) || c == 40 || c == 41 || c == 59 || c == 39 || c == 0;
}

function skipWsAndComments(): void {
  while (rPos < rLen) {
    const c = rSrc.charCodeAt(rPos);
    if (isWs(c)) {
      rPos++;
    } else if (c == 59) { // ';' line comment
      while (rPos < rLen && rSrc.charCodeAt(rPos) != 10) {
        rPos++;
      }
    } else {
      break;
    }
  }
}

export function initReader(src: string): void {
  rSrc = src;
  rPos = 0;
  rLen = src.length;
}

export function readExpr(): i32 {
  skipWsAndComments();
  if (rPos >= rLen) return VAL_EOF;

  const c = rSrc.charCodeAt(rPos);

  // List (...)
  if (c == 40) {
    rPos++;
    return readList();
  }

  // Quote 'expr -> (quote expr)
  if (c == 39) {
    rPos++;
    const inner = readExpr();
    return allocPair(makeSym(SYM_QUOTE), allocPair(inner, VAL_NIL));
  }

  // '#' dispatch: #t, #f, #(vector...)
  if (c == 35) {
    rPos++;
    if (rPos >= rLen) return VAL_EOF;
    const c2 = rSrc.charCodeAt(rPos);
    if (c2 == 116) { // #t
      rPos++;
      return VAL_TRUE;
    }
    if (c2 == 102) { // #f
      rPos++;
      return VAL_FALSE;
    }
    if (c2 == 40) { // #(vector ...)
      rPos++;
      let count: i32 = 0;
      while (true) {
        skipWsAndComments();
        if (rPos >= rLen) break;
        if (rSrc.charCodeAt(rPos) == 41) {
          rPos++;
          break;
        }
        const elem = readExpr();
        if (count < 512) {
          store<i32>(vecTmpBuf + <usize>(count << 2), elem);
          count++;
        }
      }
      const v = allocVector(count, VAL_NIL);
      for (let i: i32 = 0; i < count; i++) {
        vecSet(v, i, load<i32>(vecTmpBuf + <usize>(i << 2)));
      }
      return v;
    }
    return VAL_FALSE;
  }

  // Atom: number or symbol
  const start = rPos;
  let len: i32 = 0;
  while (rPos < rLen) {
    const ch = rSrc.charCodeAt(rPos);
    if (isDelim(ch)) break;
    if (len < 128) {
      store<u8>(identBuf + <usize>len, <u8>(ch & 0x7f));
      len++;
    }
    rPos++;
  }
  if (len == 0) {
    rPos++;
    return VAL_EOF;
  }

  // Try parsing as signed integer
  let idx: i32 = 0;
  let neg = false;
  if (load<u8>(identBuf) == 45 && len > 1) { // '-'
    neg = true;
    idx = 1;
  }
  let allDigits = idx < len;
  let numVal: i32 = 0;
  for (let i: i32 = idx; i < len; i++) {
    const b = <i32>load<u8>(identBuf + <usize>i);
    if (b >= 48 && b <= 57) {
      numVal = numVal * 10 + (b - 48);
    } else {
      allDigits = false;
      break;
    }
  }
  if (allDigits) {
    return makeFixnum(neg ? -numVal : numVal);
  }

  const id = internBytes(identBuf, len);
  return makeSym(id);
}

function readList(): i32 {
  skipWsAndComments();
  if (rPos >= rLen) return VAL_NIL;
  if (rSrc.charCodeAt(rPos) == 41) { // ')'
    rPos++;
    return VAL_NIL;
  }
  let head: i32 = VAL_NIL;
  let tail: i32 = VAL_NIL;
  while (true) {
    skipWsAndComments();
    if (rPos >= rLen) break;
    if (rSrc.charCodeAt(rPos) == 41) {
      rPos++;
      break;
    }
    const item = readExpr();
    const cell = allocPair(item, VAL_NIL);
    if (head == VAL_NIL) {
      head = cell;
      tail = cell;
    } else {
      setCdr(tail, cell);
      tail = cell;
    }
  }
  return head;
}

export function readAllProgram(src: string): i32 {
  initReader(src);
  let head: i32 = VAL_NIL;
  let tail: i32 = VAL_NIL;
  while (true) {
    const expr = readExpr();
    if (expr == VAL_EOF) break;
    const cell = allocPair(expr, VAL_NIL);
    if (head == VAL_NIL) {
      head = cell;
      tail = cell;
    } else {
      setCdr(tail, cell);
      tail = cell;
    }
  }
  return head;
}
