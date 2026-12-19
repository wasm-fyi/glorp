// R7RS Scheme Lexical-Address Bytecode Compiler with Tail-Position Tracking.
// Compiles parsed S-expressions into bytecode chunks with proper OP_TAIL_CALL
// emission, lexical (depth, slot) resolution, let/let*/letrec, cond, and/or,
// call/cc, and R7RS guard/raise prompt handlers.

import {
  SYM_AND,
  SYM_BEGIN,
  SYM_CALLCC,
  SYM_CALLCC_LONG,
  SYM_COND,
  SYM_DEFINE,
  SYM_ELSE,
  SYM_GUARD,
  SYM_IF,
  SYM_LAMBDA,
  SYM_LET,
  SYM_LETREC,
  SYM_LETSTAR,
  SYM_OR,
  SYM_QUOTE,
  SYM_RAISE,
  SYM_SET,
  VAL_FALSE,
  VAL_NIL,
  VAL_TRUE,
  VAL_VOID,
  allocPair,
  car,
  cdr,
  isPair,
  isSym,
  symId,
} from "./heap";

// Bytecode Opcodes (packed 32-bit word: op:u8 | argA:u8 | argB:i16)
export const OP_CONST: u8 = 0;
export const OP_LREF: u8 = 1;
export const OP_LSET: u8 = 2;
export const OP_GREF: u8 = 3;
export const OP_GSET: u8 = 4;
export const OP_CLOSURE: u8 = 5;
export const OP_CALL: u8 = 6;
export const OP_TAIL_CALL: u8 = 7;
export const OP_RET: u8 = 8;
export const OP_JMP: u8 = 9;
export const OP_JMP_FALSE: u8 = 10;
export const OP_POP: u8 = 11;
export const OP_DUP: u8 = 12;
export const OP_EXTEND_ENV: u8 = 13;
export const OP_ALLOC_ENV: u8 = 14;
export const OP_POP_ENV: u8 = 15;
export const OP_PUSH_PROMPT: u8 = 16;
export const OP_POP_PROMPT: u8 = 17;
export const OP_RAISE: u8 = 18;
export const OP_CALL_CC: u8 = 19;
export const OP_HALT: u8 = 20;

export const MAX_CHUNKS: i32 = 256;
export const MAX_CODE_WORDS: i32 = 16384;
export const MAX_CONSTS: i32 = 1024;

// Chunk descriptor (16 bytes): [0]=codeOff, [4]=codeLen, [8]=arity, [12]=flags
const CHUNK_STRIDE: usize = 16;
const chunkBuf: usize = memory.data(256 * 16);
export const codeWordsBuf: usize = memory.data(16384 * 4);
export const constPoolBuf: usize = memory.data(1024 * 4);

export let chunkCount: i32 = 0;
export let codeWordCount: i32 = 0;
export let constCount: i32 = 0;

// Compile-time lexical environment ribs (linked frames in static scratch buffer)
// Each rib: parentIdx(i32), count(i32), syms[16](i32) -> 72 bytes per rib
const RIB_STRIDE: usize = 72;
const ribBuf: usize = memory.data(256 * 72);
let ribCount: i32 = 0;

// Active chunk compilation state (saved/restored recursively when compiling nested lambdas)
const compStackBuf: usize = memory.data(64 * 16); // saves (chunkId, startOff, localLen)
let compDepth: i32 = 0;
let curChunkCodeBuf: usize = memory.data(64 * 2048 * 4); // per-depth staging buffer (2048 words per nesting level)

export function resetCompiler(): void {
  memory.fill(chunkBuf, 0, 256 * 16);
  memory.fill(constPoolBuf, 0, 1024 * 4);
  chunkCount = 0;
  codeWordCount = 0;
  constCount = 0;
  ribCount = 0;
  compDepth = 0;
}

@inline export function chunkCodeOff(id: i32): i32 { return load<i32>(chunkBuf + <usize>id * CHUNK_STRIDE + 0); }
@inline export function chunkCodeLen(id: i32): i32 { return load<i32>(chunkBuf + <usize>id * CHUNK_STRIDE + 4); }
@inline export function chunkArity(id: i32): i32 { return load<i32>(chunkBuf + <usize>id * CHUNK_STRIDE + 8); }

@inline function packInstr(op: u8, a: i32, b: i32): u32 {
  return (<u32>op) | ((<u32>(a & 0xff)) << 8) | ((<u32>(b & 0xffff)) << 16);
}

function stageBase(depth: i32): usize {
  return curChunkCodeBuf + <usize>(depth * 2048 * 4);
}
function stageLen(depth: i32): i32 {
  return load<i32>(compStackBuf + <usize>(depth * 16 + 4));
}
function setStageLen(depth: i32, len: i32): void {
  store<i32>(compStackBuf + <usize>(depth * 16 + 4), len);
}

function beginChunk(): i32 {
  const id = chunkCount;
  chunkCount++;
  const d = compDepth;
  compDepth++;
  store<i32>(compStackBuf + <usize>(d * 16 + 0), id);
  store<i32>(compStackBuf + <usize>(d * 16 + 4), 0);
  return id;
}

function emit(op: u8, a: i32, b: i32): i32 {
  const d = compDepth - 1;
  const pos = stageLen(d);
  store<u32>(stageBase(d) + <usize>(pos << 2), packInstr(op, a, b));
  setStageLen(d, pos + 1);
  return pos;
}

function patchB(pos: i32, target: i32): void {
  const d = compDepth - 1;
  const ptr = stageBase(d) + <usize>(pos << 2);
  const w = load<u32>(ptr);
  store<u32>(ptr, (w & 0xffff) | ((<u32>(target & 0xffff)) << 16));
}

function curPc(): i32 {
  return stageLen(compDepth - 1);
}

function endChunk(arity: i32): i32 {
  const d = compDepth - 1;
  const id = load<i32>(compStackBuf + <usize>(d * 16 + 0));
  const len = stageLen(d);
  const off = codeWordCount;
  memory.copy(codeWordsBuf + <usize>(off << 2), stageBase(d), <usize>(len << 2));
  codeWordCount += len;
  const base = chunkBuf + <usize>id * CHUNK_STRIDE;
  store<i32>(base + 0, off);
  store<i32>(base + 4, len);
  store<i32>(base + 8, arity);
  store<i32>(base + 12, 0);
  compDepth--;
  return id;
}

function addConst(val: i32): i32 {
  for (let i: i32 = 0; i < constCount; i++) {
    if (load<i32>(constPoolBuf + <usize>(i << 2)) == val) return i;
  }
  const idx = constCount;
  store<i32>(constPoolBuf + <usize>(idx << 2), val);
  constCount++;
  return idx;
}

function pushRib(parentRib: i32): i32 {
  const r = ribCount;
  ribCount++;
  const base = ribBuf + <usize>r * RIB_STRIDE;
  store<i32>(base + 0, parentRib);
  store<i32>(base + 4, 0);
  return r;
}

function ribAddSym(rib: i32, sid: i32): i32 {
  const base = ribBuf + <usize>rib * RIB_STRIDE;
  const cnt = load<i32>(base + 4);
  if (cnt < 16) {
    store<i32>(base + 8 + <usize>(cnt << 2), sid);
    store<i32>(base + 4, cnt + 1);
  }
  return cnt;
}

// Lookup symbol in lexical ribs. Returns (depth << 8) | slot, or -1 if global.
function lookupLexical(rib: i32, sid: i32): i32 {
  let depth: i32 = 0;
  let cur = rib;
  while (cur >= 0) {
    const base = ribBuf + <usize>cur * RIB_STRIDE;
    const cnt = load<i32>(base + 4);
    for (let i: i32 = 0; i < cnt; i++) {
      if (load<i32>(base + 8 + <usize>(i << 2)) == sid) {
        return (depth << 8) | i;
      }
    }
    cur = load<i32>(base + 0);
    depth++;
  }
  return -1;
}

function listLength(xs: i32): i32 {
  let n: i32 = 0;
  let cur = xs;
  while (isPair(cur)) {
    n++;
    cur = cdr(cur);
  }
  return n;
}

function compileSeq(exprs: i32, rib: i32, tail: bool): void {
  if (!isPair(exprs)) {
    emit(OP_CONST, 0, addConst(VAL_VOID));
    return;
  }
  let cur = exprs;
  while (isPair(cur)) {
    const nxt = cdr(cur);
    const isLast = !isPair(nxt);
    compileExpr(car(cur), rib, tail && isLast);
    if (!isLast) emit(OP_POP, 0, 0);
    cur = nxt;
  }
}

function compileLambda(params: i32, body: i32, parentRib: i32): void {
  const newRib = pushRib(parentRib);
  let p = params;
  let arity: i32 = 0;
  while (isPair(p)) {
    ribAddSym(newRib, symId(car(p)));
    arity++;
    p = cdr(p);
  }
  beginChunk();
  compileSeq(body, newRib, true);
  emit(OP_RET, 0, 0);
  const cid = endChunk(arity);
  emit(OP_CLOSURE, 0, cid);
}

function compileCond(clauses: i32, rib: i32, tail: bool): void {
  if (!isPair(clauses)) {
    emit(OP_CONST, 0, addConst(VAL_VOID));
    return;
  }
  const cl = car(clauses);
  const testExpr = car(cl);
  const body = cdr(cl);
  if (isSym(testExpr) && symId(testExpr) == SYM_ELSE) {
    compileSeq(body, rib, tail);
    return;
  }
  compileExpr(testExpr, rib, false);
  const jmpFalse = emit(OP_JMP_FALSE, 0, 0);
  compileSeq(body, rib, tail);
  const jmpEnd = emit(OP_JMP, 0, 0);
  patchB(jmpFalse, curPc());
  compileCond(cdr(clauses), rib, tail);
  patchB(jmpEnd, curPc());
}

function compileAnd(args: i32, rib: i32, tail: bool): void {
  if (!isPair(args)) {
    emit(OP_CONST, 0, addConst(VAL_TRUE));
    return;
  }
  if (!isPair(cdr(args))) {
    compileExpr(car(args), rib, tail);
    return;
  }
  compileExpr(car(args), rib, false);
  emit(OP_DUP, 0, 0);
  const jmpFalse = emit(OP_JMP_FALSE, 0, 0);
  emit(OP_POP, 0, 0);
  compileAnd(cdr(args), rib, tail);
  patchB(jmpFalse, curPc());
}

function compileOr(args: i32, rib: i32, tail: bool): void {
  if (!isPair(args)) {
    emit(OP_CONST, 0, addConst(VAL_FALSE));
    return;
  }
  if (!isPair(cdr(args))) {
    compileExpr(car(args), rib, tail);
    return;
  }
  compileExpr(car(args), rib, false);
  emit(OP_DUP, 0, 0);
  const jmpNext = emit(OP_JMP_FALSE, 0, 0);
  const jmpDone = emit(OP_JMP, 0, 0);
  patchB(jmpNext, curPc());
  emit(OP_POP, 0, 0);
  compileOr(cdr(args), rib, tail);
  patchB(jmpDone, curPc());
}

function compileLet(bindings: i32, body: i32, rib: i32, tail: bool): void {
  // Support named let: (let loop ((i 0) ...) body...)
  if (isSym(bindings)) {
    const loopSym = bindings;
    const realBindings = car(body);
    const realBody = cdr(body);
    const newRib = pushRib(rib);
    ribAddSym(newRib, symId(loopSym));
    emit(OP_ALLOC_ENV, 1, 0);
    const fnRib = pushRib(newRib);
    let bcur = realBindings;
    let arity: i32 = 0;
    while (isPair(bcur)) {
      ribAddSym(fnRib, symId(car(car(bcur))));
      arity++;
      bcur = cdr(bcur);
    }
    beginChunk();
    compileSeq(realBody, fnRib, true);
    emit(OP_RET, 0, 0);
    const cid = endChunk(arity);
    emit(OP_CLOSURE, 0, cid);
    emit(OP_LSET, 0, 0); // bind loopSym = closure (keeps closure on stack as callee!)
    bcur = realBindings;
    while (isPair(bcur)) {
      compileExpr(car(cdr(car(bcur))), newRib, false);
      bcur = cdr(bcur);
    }
    emit(tail ? OP_TAIL_CALL : OP_CALL, arity, 0);
    if (!tail) emit(OP_POP_ENV, 0, 0);
    return;
  }

  const newRib = pushRib(rib);
  let cur = bindings;
  let count: i32 = 0;
  while (isPair(cur)) {
    const pair = car(cur);
    compileExpr(car(cdr(pair)), rib, false);
    ribAddSym(newRib, symId(car(pair)));
    count++;
    cur = cdr(cur);
  }
  emit(OP_EXTEND_ENV, count, 0);
  compileSeq(body, newRib, tail);
  if (!tail) emit(OP_POP_ENV, 0, 0);
}

function compileLetStar(bindings: i32, body: i32, rib: i32, tail: bool): void {
  if (!isPair(bindings)) {
    compileSeq(body, rib, tail);
    return;
  }
  const pair = car(bindings);
  compileExpr(car(cdr(pair)), rib, false);
  const newRib = pushRib(rib);
  ribAddSym(newRib, symId(car(pair)));
  emit(OP_EXTEND_ENV, 1, 0);
  compileLetStar(cdr(bindings), body, newRib, tail);
  if (!tail) emit(OP_POP_ENV, 0, 0);
}

function compileLetrec(bindings: i32, body: i32, rib: i32, tail: bool): void {
  const newRib = pushRib(rib);
  let cur = bindings;
  let count: i32 = 0;
  while (isPair(cur)) {
    ribAddSym(newRib, symId(car(car(cur))));
    count++;
    cur = cdr(cur);
  }
  emit(OP_ALLOC_ENV, count, 0);
  cur = bindings;
  let slot: i32 = 0;
  while (isPair(cur)) {
    compileExpr(car(cdr(car(cur))), newRib, false);
    emit(OP_LSET, 0, slot);
    emit(OP_POP, 0, 0);
    slot++;
    cur = cdr(cur);
  }
  compileSeq(body, newRib, tail);
  if (!tail) emit(OP_POP_ENV, 0, 0);
}

function compileGuard(spec: i32, body: i32, rib: i32, tail: bool): void {
  // (guard (exn (test1 e1) ... (else eN)) body...)
  const exnSym = symId(car(spec));
  const clauses = cdr(spec);
  const pushPromptPos = emit(OP_PUSH_PROMPT, 0, 0);
  compileSeq(body, rib, false);
  emit(OP_POP_PROMPT, 0, 0);
  const jmpDone = emit(OP_JMP, 0, 0);

  // Exception handler entry: top of stack holds raised value
  patchB(pushPromptPos, curPc());
  const hRib = pushRib(rib);
  ribAddSym(hRib, exnSym);
  emit(OP_EXTEND_ENV, 1, 0);
  compileCond(clauses, hRib, tail);
  if (!tail) emit(OP_POP_ENV, 0, 0);

  patchB(jmpDone, curPc());
}

export function compileExpr(expr: i32, rib: i32, tail: bool): void {
  if (isSym(expr)) {
    const sid = symId(expr);
    const lex = lookupLexical(rib, sid);
    if (lex >= 0) {
      emit(OP_LREF, lex >> 8, lex & 0xff);
    } else {
      emit(OP_GREF, 0, sid);
    }
    return;
  }

  if (!isPair(expr)) {
    emit(OP_CONST, 0, addConst(expr));
    return;
  }

  const head = car(expr);
  const rest = cdr(expr);

  if (isSym(head)) {
    const sid = symId(head);
    if (sid == SYM_QUOTE) {
      emit(OP_CONST, 0, addConst(car(rest)));
      return;
    }
    if (sid == SYM_IF) {
      const testE = car(rest);
      const thenE = car(cdr(rest));
      const elseCell = cdr(cdr(rest));
      compileExpr(testE, rib, false);
      const jFalse = emit(OP_JMP_FALSE, 0, 0);
      compileExpr(thenE, rib, tail);
      const jEnd = emit(OP_JMP, 0, 0);
      patchB(jFalse, curPc());
      if (isPair(elseCell)) {
        compileExpr(car(elseCell), rib, tail);
      } else {
        emit(OP_CONST, 0, addConst(VAL_VOID));
      }
      patchB(jEnd, curPc());
      return;
    }
    if (sid == SYM_COND) {
      compileCond(rest, rib, tail);
      return;
    }
    if (sid == SYM_AND) {
      compileAnd(rest, rib, tail);
      return;
    }
    if (sid == SYM_OR) {
      compileOr(rest, rib, tail);
      return;
    }
    if (sid == SYM_BEGIN) {
      compileSeq(rest, rib, tail);
      return;
    }
    if (sid == SYM_DEFINE) {
      const target = car(rest);
      const valForms = cdr(rest);
      if (isPair(target)) {
        // (define (fname p1 p2 ...) body...)
        const fname = symId(car(target));
        const params = cdr(target);
        compileLambda(params, valForms, rib);
        emit(OP_GSET, 0, fname);
      } else {
        const fname = symId(target);
        compileExpr(car(valForms), rib, false);
        emit(OP_GSET, 0, fname);
      }
      return;
    }
    if (sid == SYM_SET) {
      const target = symId(car(rest));
      compileExpr(car(cdr(rest)), rib, false);
      const lex = lookupLexical(rib, target);
      if (lex >= 0) {
        emit(OP_LSET, lex >> 8, lex & 0xff);
      } else {
        emit(OP_GSET, 0, target);
      }
      return;
    }
    if (sid == SYM_LAMBDA) {
      compileLambda(car(rest), cdr(rest), rib);
      return;
    }
    if (sid == SYM_LET) {
      compileLet(car(rest), cdr(rest), rib, tail);
      return;
    }
    if (sid == SYM_LETSTAR) {
      compileLetStar(car(rest), cdr(rest), rib, tail);
      return;
    }
    if (sid == SYM_LETREC) {
      compileLetrec(car(rest), cdr(rest), rib, tail);
      return;
    }
    if (sid == SYM_CALLCC || sid == SYM_CALLCC_LONG) {
      compileExpr(car(rest), rib, false);
      emit(OP_CALL_CC, 0, 0);
      return;
    }
    if (sid == SYM_GUARD) {
      compileGuard(car(rest), cdr(rest), rib, tail);
      return;
    }
    if (sid == SYM_RAISE) {
      compileExpr(car(rest), rib, false);
      emit(OP_RAISE, 0, 0);
      return;
    }
  }

  // General procedure call (proper tail-call emission when in tail position!)
  compileExpr(head, rib, false);
  let cur = rest;
  let argc: i32 = 0;
  while (isPair(cur)) {
    compileExpr(car(cur), rib, false);
    argc++;
    cur = cdr(cur);
  }
  emit(tail ? OP_TAIL_CALL : OP_CALL, argc, 0);
}

export function compileProgram(exprList: i32): i32 {
  beginChunk();
  compileSeq(exprList, -1, false);
  emit(OP_HALT, 0, 0);
  return endChunk(0);
}
