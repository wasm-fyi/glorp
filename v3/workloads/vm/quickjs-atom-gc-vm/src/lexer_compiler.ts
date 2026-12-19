// Recursive-descent JavaScript-subset Lexer & QuickJS-style Bytecode Compiler.
// Supports: let/var, function declarations & closures (with upvalue capture),
// if/else, while, for, return, try { ... } catch (e) { ... }, throw,
// object literals {a: 1, b: 2}, array literals [1, 2], dot/bracket property access,
// method calls, binary/unary operators, and interned JSAtoms.

import { internSlice } from "./atoms";
import * as op from "./opcodes";

const MAX_CODE: i32 = 32768;
const MAX_FUNCS: i32 = 128;
const MAX_LOCALS_FN: i32 = 64;
const MAX_UPVALS_FN: i32 = 32;
const MAX_SRC: i32 = 24576;
const MAX_ICS: i32 = 1024;

export const codeBuf: usize = memory.data(MAX_CODE);
export let codeLen: i32 = 0;

// Function metadata (16 bytes each): codeOff, codeLen, nParams, nLocals | nUpvals
const fnCodeOff: usize = memory.data(MAX_FUNCS * 4);
const fnCodeLen: usize = memory.data(MAX_FUNCS * 4);
const fnNParams: usize = memory.data(MAX_FUNCS * 4);
const fnNLocals: usize = memory.data(MAX_FUNCS * 4);
const fnNUpvals: usize = memory.data(MAX_FUNCS * 4);
const fnNameAtom: usize = memory.data(MAX_FUNCS * 4);
export let funcCount: i32 = 0;

// Inline cache table for OP_GET_FIELD / OP_PUT_FIELD (16 bytes per IC slot)
//   +0: shapeId (i32), +4: slotOrNewShape (i32), +8: slot (i32), +12: flags (i32)
export const icBuf: usize = memory.data(MAX_ICS * 16);
export let icCount: i32 = 0;

const srcBuf: usize = memory.data(MAX_SRC);
let srcLen: i32 = 0;
let pos: i32 = 0;

// Token types
const TK_EOF: i32 = 0;
const TK_NUM: i32 = 1;
const TK_IDENT: i32 = 2;
const TK_STR: i32 = 3;
const TK_LET: i32 = 4;
const TK_FN: i32 = 5;
const TK_IF: i32 = 6;
const TK_ELSE: i32 = 7;
const TK_WHILE: i32 = 8;
const TK_FOR: i32 = 9;
const TK_RETURN: i32 = 10;
const TK_TRY: i32 = 11;
const TK_CATCH: i32 = 12;
const TK_THROW: i32 = 13;
const TK_TRUE: i32 = 14;
const TK_FALSE: i32 = 15;
const TK_LE: i32 = 16;
const TK_EQ: i32 = 17;
const TK_NEQ: i32 = 18;
const TK_SHL: i32 = 19;
const TK_SAR: i32 = 20;
const TK_PLUS_EQ: i32 = 21;
const TK_PLUS_PLUS: i32 = 22;
const TK_GE: i32 = 23;

let curTok: i32 = 0;
let curInt: i32 = 0;
let curAtom: i32 = 0;

// Lexical scope tracking (supports up to 8 nested function scopes)
const MAX_SCOPES: i32 = 8;
const scFnId: usize = memory.data(MAX_SCOPES * 4);
const scCodeStart: usize = memory.data(MAX_SCOPES * 4);
const scLocAtom: usize = memory.data(MAX_SCOPES * MAX_LOCALS_FN * 4);
const scLocCount: usize = memory.data(MAX_SCOPES * 4);
const scUpvAtom: usize = memory.data(MAX_SCOPES * MAX_UPVALS_FN * 4);
const scUpvFromLocal: usize = memory.data(MAX_SCOPES * MAX_UPVALS_FN * 4);
const scUpvParentIdx: usize = memory.data(MAX_SCOPES * MAX_UPVALS_FN * 4);
const scUpvCount: usize = memory.data(MAX_SCOPES * 4);
let scopeDepth: i32 = 0;

export function resetCompiler(): void {
  codeLen = 0;
  funcCount = 0;
  icCount = 0;
  scopeDepth = 0;
  memory.fill(icBuf, 0xFF, <usize>(MAX_ICS * 16));
}

export function getFnCodeOff(id: i32): i32 { return load<i32>(fnCodeOff + <usize>(id << 2)); }
export function getFnCodeLen(id: i32): i32 { return load<i32>(fnCodeLen + <usize>(id << 2)); }
export function getFnNParams(id: i32): i32 { return load<i32>(fnNParams + <usize>(id << 2)); }
export function getFnNLocals(id: i32): i32 { return load<i32>(fnNLocals + <usize>(id << 2)); }
export function getFnNUpvals(id: i32): i32 { return load<i32>(fnNUpvals + <usize>(id << 2)); }

@inline function emitU8(b: u8): void {
  if (codeLen < MAX_CODE) {
    store<u8>(codeBuf + <usize>codeLen, b);
    codeLen++;
  }
}
@inline function emitU16(v: i32): void {
  emitU8(<u8>(v & 0xFF));
  emitU8(<u8>((v >> 8) & 0xFF));
}
@inline function emitI32(v: i32): void {
  emitU8(<u8>(v & 0xFF));
  emitU8(<u8>((v >> 8) & 0xFF));
  emitU8(<u8>((v >> 16) & 0xFF));
  emitU8(<u8>((v >> 24) & 0xFF));
}
@inline function patchI32(off: i32, v: i32): void {
  store<u8>(codeBuf + <usize>off, <u8>(v & 0xFF));
  store<u8>(codeBuf + <usize>(off + 1), <u8>((v >> 8) & 0xFF));
  store<u8>(codeBuf + <usize>(off + 2), <u8>((v >> 16) & 0xFF));
  store<u8>(codeBuf + <usize>(off + 3), <u8>((v >> 24) & 0xFF));
}

function allocIc(): i32 {
  if (icCount >= MAX_ICS) return MAX_ICS - 1;
  return icCount++;
}

function isAlpha(c: i32): bool {
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;
}
function isDigit(c: i32): bool {
  return c >= 48 && c <= 57;
}
function isAlnum(c: i32): bool {
  return isAlpha(c) || isDigit(c);
}

function matchKw(start: i32, len: i32, kw: string): bool {
  if (len != kw.length) return false;
  for (let i = 0; i < len; i++) {
    if (<i32>load<u8>(srcBuf + <usize>(start + i)) != kw.charCodeAt(i)) return false;
  }
  return true;
}

function nextToken(): void {
  while (pos < srcLen) {
    const c = <i32>load<u8>(srcBuf + <usize>pos);
    if (c == 32 || c == 9 || c == 10 || c == 13) {
      pos++;
      continue;
    }
    if (c == 47 && pos + 1 < srcLen && <i32>load<u8>(srcBuf + <usize>(pos + 1)) == 47) {
      pos += 2;
      while (pos < srcLen && <i32>load<u8>(srcBuf + <usize>pos) != 10) pos++;
      continue;
    }
    break;
  }
  if (pos >= srcLen) {
    curTok = TK_EOF;
    return;
  }
  const c = <i32>load<u8>(srcBuf + <usize>pos);
  if (isDigit(c)) {
    let v: i32 = 0;
    while (pos < srcLen && isDigit(<i32>load<u8>(srcBuf + <usize>pos))) {
      v = v * 10 + (<i32>load<u8>(srcBuf + <usize>pos) - 48);
      pos++;
    }
    curTok = TK_NUM;
    curInt = v;
    return;
  }
  if (c == 34 || c == 39) {
    const q = c;
    pos++;
    const sStart = pos;
    while (pos < srcLen && <i32>load<u8>(srcBuf + <usize>pos) != q) pos++;
    curAtom = internSlice(srcBuf + <usize>sStart, pos - sStart);
    if (pos < srcLen) pos++;
    curTok = TK_STR;
    return;
  }
  if (isAlpha(c)) {
    const sStart = pos;
    while (pos < srcLen && isAlnum(<i32>load<u8>(srcBuf + <usize>pos))) pos++;
    const len = pos - sStart;
    if (matchKw(sStart, len, "let") || matchKw(sStart, len, "var")) { curTok = TK_LET; return; }
    if (matchKw(sStart, len, "function")) { curTok = TK_FN; return; }
    if (matchKw(sStart, len, "if")) { curTok = TK_IF; return; }
    if (matchKw(sStart, len, "else")) { curTok = TK_ELSE; return; }
    if (matchKw(sStart, len, "while")) { curTok = TK_WHILE; return; }
    if (matchKw(sStart, len, "for")) { curTok = TK_FOR; return; }
    if (matchKw(sStart, len, "return")) { curTok = TK_RETURN; return; }
    if (matchKw(sStart, len, "try")) { curTok = TK_TRY; return; }
    if (matchKw(sStart, len, "catch")) { curTok = TK_CATCH; return; }
    if (matchKw(sStart, len, "throw")) { curTok = TK_THROW; return; }
    if (matchKw(sStart, len, "true")) { curTok = TK_TRUE; return; }
    if (matchKw(sStart, len, "false")) { curTok = TK_FALSE; return; }
    curAtom = internSlice(srcBuf + <usize>sStart, len);
    curTok = TK_IDENT;
    return;
  }
  const n = pos + 1 < srcLen ? <i32>load<u8>(srcBuf + <usize>(pos + 1)) : 0;
  if (c == 60 && n == 61) { pos += 2; curTok = TK_LE; return; }
  if (c == 62 && n == 61) { pos += 2; curTok = TK_GE; return; }
  if (c == 60 && n == 60) { pos += 2; curTok = TK_SHL; return; }
  if (c == 62 && n == 62) { pos += 2; curTok = TK_SAR; return; }
  if (c == 61 && n == 61) { pos += 2; curTok = TK_EQ; return; }
  if (c == 33 && n == 61) { pos += 2; curTok = TK_NEQ; return; }
  if (c == 43 && n == 61) { pos += 2; curTok = TK_PLUS_EQ; return; }
  if (c == 43 && n == 43) { pos += 2; curTok = TK_PLUS_PLUS; return; }
  pos++;
  curTok = c;
}

function addLocal(depth: i32, atom: i32): i32 {
  const cnt = load<i32>(scLocCount + <usize>(depth << 2));
  const base = depth * MAX_LOCALS_FN;
  for (let i = 0; i < cnt; i++) {
    if (load<i32>(scLocAtom + <usize>((base + i) << 2)) == atom) return i;
  }
  if (cnt >= MAX_LOCALS_FN) return MAX_LOCALS_FN - 1;
  store<i32>(scLocAtom + <usize>((base + cnt) << 2), atom);
  store<i32>(scLocCount + <usize>(depth << 2), cnt + 1);
  return cnt;
}

function findLocal(depth: i32, atom: i32): i32 {
  const cnt = load<i32>(scLocCount + <usize>(depth << 2));
  const base = depth * MAX_LOCALS_FN;
  for (let i = 0; i < cnt; i++) {
    if (load<i32>(scLocAtom + <usize>((base + i) << 2)) == atom) return i;
  }
  return -1;
}

function resolveUpvalue(depth: i32, atom: i32): i32 {
  if (depth <= 0) return -1;
  // Check existing upvalues on current scope
  const ucnt = load<i32>(scUpvCount + <usize>(depth << 2));
  const ubase = depth * MAX_UPVALS_FN;
  for (let i = 0; i < ucnt; i++) {
    if (load<i32>(scUpvAtom + <usize>((ubase + i) << 2)) == atom) return i;
  }
  // Check parent locals
  const ploc = findLocal(depth - 1, atom);
  if (ploc >= 0) {
    if (ucnt >= MAX_UPVALS_FN) return -1;
    store<i32>(scUpvAtom + <usize>((ubase + ucnt) << 2), atom);
    store<i32>(scUpvFromLocal + <usize>((ubase + ucnt) << 2), 1);
    store<i32>(scUpvParentIdx + <usize>((ubase + ucnt) << 2), ploc);
    store<i32>(scUpvCount + <usize>(depth << 2), ucnt + 1);
    return ucnt;
  }
  // Recurse into parent upvalues
  const pup = resolveUpvalue(depth - 1, atom);
  if (pup >= 0 && ucnt < MAX_UPVALS_FN) {
    store<i32>(scUpvAtom + <usize>((ubase + ucnt) << 2), atom);
    store<i32>(scUpvFromLocal + <usize>((ubase + ucnt) << 2), 0);
    store<i32>(scUpvParentIdx + <usize>((ubase + ucnt) << 2), pup);
    store<i32>(scUpvCount + <usize>(depth << 2), ucnt + 1);
    return ucnt;
  }
  return -1;
}

function curRelPc(): i32 {
  return codeLen - load<i32>(scCodeStart + <usize>(scopeDepth << 2));
}

function parsePrimary(): void {
  if (curTok == TK_NUM) {
    emitU8(op.OP_PUSH_I32);
    emitI32(curInt);
    nextToken();
    return;
  }
  if (curTok == TK_STR) {
    emitU8(op.OP_PUSH_ATOM);
    emitI32(curAtom);
    nextToken();
    return;
  }
  if (curTok == TK_TRUE) { emitU8(op.OP_TRUE); nextToken(); return; }
  if (curTok == TK_FALSE) { emitU8(op.OP_FALSE); nextToken(); return; }
  if (curTok == 40) { // '('
    nextToken();
    parseExpr();
    if (curTok == 41) nextToken();
    return;
  }
  if (curTok == 91) { // '[' array literal
    nextToken();
    let count: i32 = 0;
    while (curTok != 93 && curTok != TK_EOF) {
      parseExpr();
      count++;
      if (curTok == 44) nextToken();
      else break;
    }
    if (curTok == 93) nextToken();
    emitU8(op.OP_ARRAY);
    emitU16(count);
    return;
  }
  if (curTok == 123) { // '{' object literal
    nextToken();
    emitU8(op.OP_OBJECT);
    while (curTok != 125 && curTok != TK_EOF) {
      const kAtom = curAtom;
      nextToken();
      if (curTok == 58) nextToken(); // ':'
      emitU8(op.OP_DUP);
      parseExpr();
      emitU8(op.OP_PUT_FIELD);
      emitI32(kAtom);
      emitU16(allocIc());
      emitU8(op.OP_DROP);
      if (curTok == 44) nextToken();
      else break;
    }
    if (curTok == 125) nextToken();
    return;
  }
  if (curTok == TK_FN) {
    parseFunction(false);
    return;
  }
  if (curTok == TK_IDENT) {
    const atom = curAtom;
    nextToken();
    const loc = findLocal(scopeDepth, atom);
    if (loc >= 0) {
      emitU8(op.OP_GET_LOC);
      emitU16(loc);
      return;
    }
    const upv = resolveUpvalue(scopeDepth, atom);
    if (upv >= 0) {
      emitU8(op.OP_GET_UPVAL);
      emitU16(upv);
      return;
    }
    emitU8(op.OP_GET_GLOBAL);
    emitI32(atom);
    return;
  }
  emitU8(op.OP_UNDEFINED);
  if (curTok != TK_EOF && curTok != 125 && curTok != 59 && curTok != 41 && curTok != 93 && curTok != 44) {
    nextToken();
  }
}

function parsePostfix(): void {
  parsePrimary();
  while (true) {
    if (curTok == 46) { // '.'
      nextToken();
      const prop = curAtom;
      nextToken();
      if (curTok == 40) { // method call obj.m(args)
        nextToken();
        let argc: i32 = 0;
        while (curTok != 41 && curTok != TK_EOF) {
          parseExpr();
          argc++;
          if (curTok == 44) nextToken();
          else break;
        }
        if (curTok == 41) nextToken();
        emitU8(op.OP_CALL_METHOD);
        emitI32(prop);
        emitU16(argc);
      } else if (curTok == 61) { // obj.p = val
        nextToken();
        parseExpr();
        emitU8(op.OP_PUT_FIELD);
        emitI32(prop);
        emitU16(allocIc());
      } else {
        emitU8(op.OP_GET_FIELD);
        emitI32(prop);
        emitU16(allocIc());
      }
      continue;
    }
    if (curTok == 91) { // '['
      nextToken();
      parseExpr();
      if (curTok == 93) nextToken();
      if (curTok == 61) { // arr[i] = val
        nextToken();
        parseExpr();
        emitU8(op.OP_PUT_ELEM);
      } else {
        emitU8(op.OP_GET_ELEM);
      }
      continue;
    }
    if (curTok == 40) { // '(' call
      nextToken();
      let argc: i32 = 0;
      while (curTok != 41 && curTok != TK_EOF) {
        parseExpr();
        argc++;
        if (curTok == 44) nextToken();
        else break;
      }
      if (curTok == 41) nextToken();
      emitU8(op.OP_CALL);
      emitU16(argc);
      continue;
    }
    break;
  }
}

function parseUnary(): void {
  if (curTok == 45) { // '-'
    nextToken();
    parseUnary();
    emitU8(op.OP_NEG);
    return;
  }
  if (curTok == 33) { // '!'
    nextToken();
    parseUnary();
    emitU8(op.OP_NOT);
    return;
  }
  parsePostfix();
}

function parseMul(): void {
  parseUnary();
  while (curTok == 42 || curTok == 47 || curTok == 37) {
    const t = curTok;
    nextToken();
    parseUnary();
    emitU8(t == 42 ? op.OP_MUL : (t == 47 ? op.OP_DIV : op.OP_MOD));
  }
}

function parseAdd(): void {
  parseMul();
  while (curTok == 43 || curTok == 45) {
    const t = curTok;
    nextToken();
    parseMul();
    emitU8(t == 43 ? op.OP_ADD : op.OP_SUB);
  }
}

function parseShift(): void {
  parseAdd();
  while (curTok == TK_SHL || curTok == TK_SAR) {
    const t = curTok;
    nextToken();
    parseAdd();
    emitU8(t == TK_SHL ? op.OP_SHL : op.OP_SAR);
  }
}

function parseRel(): void {
  parseShift();
  while (
    curTok == 60 || curTok == TK_LE ||
    curTok == 62 || curTok == TK_GE ||
    curTok == TK_EQ || curTok == TK_NEQ
  ) {
    const t = curTok;
    nextToken();
    parseShift();
    if (t == 60) emitU8(op.OP_LT);
    else if (t == TK_LE) emitU8(op.OP_LE);
    else if (t == 62) emitU8(op.OP_GT);
    else if (t == TK_GE) emitU8(op.OP_GE);
    else if (t == TK_EQ) emitU8(op.OP_EQ);
    else emitU8(op.OP_NEQ);
  }
}

function parseBit(): void {
  parseRel();
  while (curTok == 38 || curTok == 124 || curTok == 94) {
    const t = curTok;
    nextToken();
    parseRel();
    emitU8(t == 38 ? op.OP_BITAND : (t == 124 ? op.OP_BITOR : op.OP_BITXOR));
  }
}

function parseExpr(): void {
  // Handle simple `ident = expr` or `ident += expr` or `ident++` lookahead cleanly
  if (curTok == TK_IDENT) {
    const savedPos = pos;
    const savedAtom = curAtom;
    nextToken();
    if (curTok == 61) { // '='
      nextToken();
      parseExpr();
      emitSetVar(savedAtom);
      return;
    }
    if (curTok == TK_PLUS_EQ) {
      nextToken();
      emitGetVar(savedAtom);
      parseExpr();
      emitU8(op.OP_ADD);
      emitSetVar(savedAtom);
      return;
    }
    if (curTok == TK_PLUS_PLUS) {
      nextToken();
      emitGetVar(savedAtom);
      emitU8(op.OP_PUSH_I32);
      emitI32(1);
      emitU8(op.OP_ADD);
      emitSetVar(savedAtom);
      return;
    }
    // Rewind token state
    pos = savedPos;
    curTok = TK_IDENT;
    curAtom = savedAtom;
  }
  parseBit();
}

function emitGetVar(atom: i32): void {
  const loc = findLocal(scopeDepth, atom);
  if (loc >= 0) { emitU8(op.OP_GET_LOC); emitU16(loc); return; }
  const upv = resolveUpvalue(scopeDepth, atom);
  if (upv >= 0) { emitU8(op.OP_GET_UPVAL); emitU16(upv); return; }
  emitU8(op.OP_GET_GLOBAL); emitI32(atom);
}

function emitSetVar(atom: i32): void {
  const loc = findLocal(scopeDepth, atom);
  if (loc >= 0) { emitU8(op.OP_SET_LOC); emitU16(loc); return; }
  const upv = resolveUpvalue(scopeDepth, atom);
  if (upv >= 0) { emitU8(op.OP_SET_UPVAL); emitU16(upv); return; }
  emitU8(op.OP_SET_GLOBAL); emitI32(atom);
}

function parseBlock(): void {
  if (curTok == 123) nextToken(); // '{'
  while (curTok != 125 && curTok != TK_EOF) {
    parseStmt();
  }
  if (curTok == 125) nextToken();
}

function parseFunction(isDecl: bool): void {
  nextToken(); // consume 'function'
  let nameAtom: i32 = 0;
  if (curTok == TK_IDENT) {
    nameAtom = curAtom;
    nextToken();
  }
  if (curTok == 40) nextToken(); // '('
  const fnId = funcCount++;
  const childDepth = scopeDepth + 1;
  store<i32>(scFnId + <usize>(childDepth << 2), fnId);
  store<i32>(scLocCount + <usize>(childDepth << 2), 0);
  store<i32>(scUpvCount + <usize>(childDepth << 2), 0);

  let nParams: i32 = 0;
  while (curTok != 41 && curTok != TK_EOF) {
    if (curTok == TK_IDENT) {
      addLocal(childDepth, curAtom);
      nParams++;
      nextToken();
    }
    if (curTok == 44) nextToken();
    else break;
  }
  if (curTok == 41) nextToken();

  // Jump over inner function body in enclosing bytecode stream
  emitU8(op.OP_GOTO);
  const skipPatch = codeLen;
  emitI32(0);

  const fnStart = codeLen;
  store<i32>(scCodeStart + <usize>(childDepth << 2), fnStart);
  scopeDepth = childDepth;
  parseBlock();
  emitU8(op.OP_UNDEFINED);
  emitU8(op.OP_RETURN);
  const fnEnd = codeLen;
  const nUpvals = load<i32>(scUpvCount + <usize>(childDepth << 2));
  const nLocals = load<i32>(scLocCount + <usize>(childDepth << 2));
  scopeDepth--;

  patchI32(skipPatch, fnEnd - load<i32>(scCodeStart + <usize>(scopeDepth << 2)));

  store<i32>(fnCodeOff + <usize>(fnId << 2), fnStart);
  store<i32>(fnCodeLen + <usize>(fnId << 2), fnEnd - fnStart);
  store<i32>(fnNParams + <usize>(fnId << 2), nParams);
  store<i32>(fnNLocals + <usize>(fnId << 2), nLocals);
  store<i32>(fnNUpvals + <usize>(fnId << 2), nUpvals);
  store<i32>(fnNameAtom + <usize>(fnId << 2), nameAtom);

  // Materialize closure & bind captured upvalues in parent scope
  emitU8(op.OP_CLOSURE);
  emitU16(fnId);
  emitU16(nUpvals);
  const ubase = childDepth * MAX_UPVALS_FN;
  for (let u = 0; u < nUpvals; u++) {
    const fromLoc = load<i32>(scUpvFromLocal + <usize>((ubase + u) << 2));
    const pidx = load<i32>(scUpvParentIdx + <usize>((ubase + u) << 2));
    emitU8(fromLoc != 0 ? op.OP_GET_LOC : op.OP_GET_UPVAL);
    emitU16(pidx);
    emitU8(op.OP_BIND_UPVAL);
    emitU16(u);
  }

  if (isDecl && nameAtom != 0) {
    if (scopeDepth == 0) {
      emitU8(op.OP_SET_GLOBAL);
      emitI32(nameAtom);
    } else {
      const slot = addLocal(scopeDepth, nameAtom);
      emitU8(op.OP_SET_LOC);
      emitU16(slot);
    }
    emitU8(op.OP_DROP);
  }
}

function parseStmt(): void {
  if (curTok == 59) {
    nextToken();
    return;
  }
  if (curTok == TK_LET) {
    nextToken();
    const atom = curAtom;
    nextToken();
    const slot = addLocal(scopeDepth, atom);
    if (curTok == 61) {
      nextToken();
      parseExpr();
    } else {
      emitU8(op.OP_UNDEFINED);
    }
    emitU8(op.OP_SET_LOC);
    emitU16(slot);
    emitU8(op.OP_DROP);
    if (curTok == 59) nextToken();
    return;
  }
  if (curTok == TK_FN) {
    parseFunction(true);
    return;
  }
  if (curTok == TK_IF) {
    nextToken();
    if (curTok == 40) nextToken();
    parseExpr();
    if (curTok == 41) nextToken();
    emitU8(op.OP_IF_FALSE);
    const elsePatch = codeLen;
    emitI32(0);
    if (curTok == 123) parseBlock(); else parseStmt();
    if (curTok == TK_ELSE) {
      nextToken();
      emitU8(op.OP_GOTO);
      const endPatch = codeLen;
      emitI32(0);
      patchI32(elsePatch, curRelPc());
      if (curTok == 123) parseBlock(); else parseStmt();
      patchI32(endPatch, curRelPc());
    } else {
      patchI32(elsePatch, curRelPc());
    }
    return;
  }
  if (curTok == TK_WHILE) {
    nextToken();
    const loopPc = curRelPc();
    if (curTok == 40) nextToken();
    parseExpr();
    if (curTok == 41) nextToken();
    emitU8(op.OP_IF_FALSE);
    const exitPatch = codeLen;
    emitI32(0);
    if (curTok == 123) parseBlock(); else parseStmt();
    emitU8(op.OP_GOTO);
    emitI32(loopPc);
    patchI32(exitPatch, curRelPc());
    return;
  }
  if (curTok == TK_FOR) {
    nextToken();
    if (curTok == 40) nextToken();
    if (curTok != 59) parseStmt(); else nextToken();
    const condPc = curRelPc();
    if (curTok != 59) parseExpr(); else emitU8(op.OP_TRUE);
    if (curTok == 59) nextToken();
    emitU8(op.OP_IF_FALSE);
    const exitPatch = codeLen;
    emitI32(0);
    emitU8(op.OP_GOTO);
    const bodyPatch = codeLen;
    emitI32(0);
    const stepPc = curRelPc();
    if (curTok != 41) { parseExpr(); emitU8(op.OP_DROP); }
    if (curTok == 41) nextToken();
    emitU8(op.OP_GOTO);
    emitI32(condPc);
    patchI32(bodyPatch, curRelPc());
    if (curTok == 123) parseBlock(); else parseStmt();
    emitU8(op.OP_GOTO);
    emitI32(stepPc);
    patchI32(exitPatch, curRelPc());
    return;
  }
  if (curTok == TK_TRY) {
    nextToken();
    emitU8(op.OP_TRY);
    const endPatch = codeLen;
    emitI32(0);
    const catchPatch = codeLen;
    emitI32(0);
    parseBlock();
    const tryEndPc = curRelPc();
    patchI32(endPatch, tryEndPc);
    emitU8(op.OP_GOTO);
    const afterCatchPatch = codeLen;
    emitI32(0);
    patchI32(catchPatch, curRelPc());
    if (curTok == TK_CATCH) {
      nextToken();
      if (curTok == 40) {
        nextToken();
        const errSlot = addLocal(scopeDepth, curAtom);
        nextToken();
        if (curTok == 41) nextToken();
        emitU8(op.OP_SET_LOC);
        emitU16(errSlot);
      }
      emitU8(op.OP_DROP);
      parseBlock();
    }
    patchI32(afterCatchPatch, curRelPc());
    return;
  }
  if (curTok == TK_THROW) {
    nextToken();
    parseExpr();
    emitU8(op.OP_THROW);
    if (curTok == 59) nextToken();
    return;
  }
  if (curTok == TK_RETURN) {
    nextToken();
    if (curTok != 59 && curTok != 125) {
      parseExpr();
    } else {
      emitU8(op.OP_UNDEFINED);
    }
    emitU8(op.OP_RETURN);
    if (curTok == 59) nextToken();
    return;
  }
  if (curTok == 123) {
    parseBlock();
    return;
  }
  parseExpr();
  emitU8(op.OP_DROP);
  if (curTok == 59) nextToken();
}

export function compileJsProgram(src: string): i32 {
  const n = min<i32>(src.length, MAX_SRC - 1);
  for (let i = 0; i < n; i++) {
    store<u8>(srcBuf + <usize>i, <u8>src.charCodeAt(i));
  }
  srcLen = n;
  pos = 0;

  const mainId = funcCount++;
  scopeDepth = 0;
  store<i32>(scFnId, mainId);
  store<i32>(scCodeStart, codeLen);
  store<i32>(scLocCount, 0);
  store<i32>(scUpvCount, 0);
  store<i32>(fnCodeOff + <usize>(mainId << 2), codeLen);

  nextToken();
  while (curTok != TK_EOF) {
    parseStmt();
  }
  emitU8(op.OP_UNDEFINED);
  emitU8(op.OP_RETURN);

  store<i32>(fnCodeLen + <usize>(mainId << 2), codeLen - load<i32>(fnCodeOff + <usize>(mainId << 2)));
  store<i32>(fnNParams + <usize>(mainId << 2), 0);
  store<i32>(fnNLocals + <usize>(mainId << 2), load<i32>(scLocCount));
  store<i32>(fnNUpvals + <usize>(mainId << 2), 0);
  return mainId;
}
