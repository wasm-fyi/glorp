import { numberVal, objVal } from "./value";
import {
  OP_CONSTANT,
  OP_NIL,
  OP_TRUE,
  OP_FALSE,
  OP_POP,
  OP_GET_LOCAL,
  OP_SET_LOCAL,
  OP_GET_GLOBAL,
  OP_DEFINE_GLOBAL,
  OP_SET_GLOBAL,
  OP_GET_UPVALUE,
  OP_SET_UPVALUE,
  OP_GET_PROPERTY,
  OP_SET_PROPERTY,
  OP_GET_SUPER,
  OP_EQUAL,
  OP_GREATER,
  OP_LESS,
  OP_ADD,
  OP_SUBTRACT,
  OP_MULTIPLY,
  OP_DIVIDE,
  OP_NOT,
  OP_NEGATE,
  OP_PRINT,
  OP_JUMP,
  OP_JUMP_IF_FALSE,
  OP_LOOP,
  OP_CALL,
  OP_INVOKE,
  OP_SUPER_INVOKE,
  OP_CLOSURE,
  OP_CLOSE_UPVALUE,
  OP_RETURN,
  OP_CLASS,
  OP_INHERIT,
  OP_METHOD,
  allocChunk,
  chunkCodeLen,
  chunkWriteByte,
  chunkPatchByte,
  chunkAddConstant,
} from "./chunk";
import {
  internSourceString,
  newFunction,
  objGetB,
  objSetA,
  objSetB,
  objGetC,
  markObject,
} from "./object";
import {
  TOK_LEFT_PAREN,
  TOK_RIGHT_PAREN,
  TOK_LEFT_BRACE,
  TOK_RIGHT_BRACE,
  TOK_COMMA,
  TOK_DOT,
  TOK_MINUS,
  TOK_PLUS,
  TOK_SEMICOLON,
  TOK_SLASH,
  TOK_STAR,
  TOK_BANG,
  TOK_BANG_EQUAL,
  TOK_EQUAL,
  TOK_EQUAL_EQUAL,
  TOK_GREATER,
  TOK_GREATER_EQUAL,
  TOK_LESS,
  TOK_LESS_EQUAL,
  TOK_IDENTIFIER,
  TOK_STRING,
  TOK_NUMBER,
  TOK_AND,
  TOK_CLASS,
  TOK_ELSE,
  TOK_FALSE,
  TOK_FOR,
  TOK_FUN,
  TOK_IF,
  TOK_NIL,
  TOK_OR,
  TOK_PRINT,
  TOK_RETURN,
  TOK_SUPER,
  TOK_THIS,
  TOK_TRUE,
  TOK_VAR,
  TOK_WHILE,
  TOK_ERROR,
  TOK_EOF,
  srcStr,
  initScanner,
  scanToken,
  scanTokType,
  scanTokStart,
  scanTokLen,
  scanTokLine,
} from "./scanner";

const PREC_NONE: u8 = 0;
const PREC_ASSIGNMENT: u8 = 1;
const PREC_OR: u8 = 2;
const PREC_AND: u8 = 3;
const PREC_EQUALITY: u8 = 4;
const PREC_COMPARISON: u8 = 5;
const PREC_TERM: u8 = 6;
const PREC_FACTOR: u8 = 7;
const PREC_UNARY: u8 = 8;
const PREC_CALL: u8 = 9;
const PREC_PRIMARY: u8 = 10;

const FN_TYPE_FUNCTION: u8 = 0;
const FN_TYPE_INITIALIZER: u8 = 1;
const FN_TYPE_METHOD: u8 = 2;
const FN_TYPE_SCRIPT: u8 = 3;

const MAX_COMPILERS: i32 = 12;
const MAX_LOCALS: i32 = 64;
const MAX_UPVALUES: i32 = 16;

// Compiler storage in static memory:
// Per compiler: fnObj(4), fnType(4), localCount(4), scopeDepth(4) => 16 bytes
const COMP_META: usize = memory.data(MAX_COMPILERS * 16);
// Locals per compiler: start(4), len(4), depth(4), isCaptured(4) => 16 bytes
const COMP_LOCALS: usize = memory.data(MAX_COMPILERS * MAX_LOCALS * 16);
// Upvalues per compiler: index(4), isLocal(4) => 8 bytes
const COMP_UPVALS: usize = memory.data(MAX_COMPILERS * MAX_UPVALUES * 8);

const MAX_CLASSES: i32 = 8;
const CLASS_HAS_SUPER: usize = memory.data(MAX_CLASSES * 4);

let compDepth: i32 = -1;
let classDepth: i32 = -1;

// Parser state (current + previous token)
let curType: u8 = TOK_EOF;
let curStart: i32 = 0;
let curLen: i32 = 0;
let curLine: i32 = 1;

let prevType: u8 = TOK_EOF;
let prevStart: i32 = 0;
let prevLen: i32 = 0;
let prevLine: i32 = 1;

export let hadCompileError: bool = false;
let panicMode: bool = false;

export function markCompilerRoots(): void {
  for (let i: i32 = 0; i <= compDepth; i++) {
    const fnObj = load<i32>(COMP_META + <usize>(i * 16));
    markObject(fnObj);
  }
}

@inline function curFn(): i32 { return load<i32>(COMP_META + <usize>(compDepth * 16)); }
@inline function curFnType(): u8 { return u8(load<i32>(COMP_META + <usize>(compDepth * 16 + 4))); }
@inline function curLocalCount(): i32 { return load<i32>(COMP_META + <usize>(compDepth * 16 + 8)); }
@inline function setLocalCount(v: i32): void { store<i32>(COMP_META + <usize>(compDepth * 16 + 8), v); }
@inline function curScopeDepth(): i32 { return load<i32>(COMP_META + <usize>(compDepth * 16 + 12)); }
@inline function setScopeDepth(v: i32): void { store<i32>(COMP_META + <usize>(compDepth * 16 + 12), v); }
@inline function curChunk(): i32 { return objGetC(curFn()); }

@inline
function localPtr(cIdx: i32, lIdx: i32): usize {
  return COMP_LOCALS + <usize>((cIdx * MAX_LOCALS + lIdx) * 16);
}

@inline
function upvalPtr(cIdx: i32, uIdx: i32): usize {
  return COMP_UPVALS + <usize>((cIdx * MAX_UPVALUES + uIdx) * 8);
}

function pushCompiler(fnType: u8, nameStart: i32, nameLen: i32): void {
  compDepth++;
  const cid = allocChunk();
  const nameObj = nameLen > 0 ? internSourceString(srcStr, nameStart, nameLen) : -1;
  const fnObj = newFunction(0, cid, nameObj);
  store<i32>(COMP_META + <usize>(compDepth * 16), fnObj);
  store<i32>(COMP_META + <usize>(compDepth * 16 + 4), i32(fnType));
  store<i32>(COMP_META + <usize>(compDepth * 16 + 8), 1);
  store<i32>(COMP_META + <usize>(compDepth * 16 + 12), 0);

  // Slot 0 reserved for receiver ("this") or function itself ("")
  const p = localPtr(compDepth, 0);
  if (fnType != FN_TYPE_FUNCTION && fnType != FN_TYPE_SCRIPT) {
    // Use magic marker start=-2 for "this"
    store<i32>(p, -2);
    store<i32>(p + 4, 4);
  } else {
    store<i32>(p, 0);
    store<i32>(p + 4, 0);
  }
  store<i32>(p + 8, 0);
  store<i32>(p + 12, 0);
}

function errorAt(line: i32): void {
  if (panicMode) return;
  panicMode = true;
  hadCompileError = true;
}

function advance(): void {
  prevType = curType;
  prevStart = curStart;
  prevLen = curLen;
  prevLine = curLine;

  while (true) {
    scanToken();
    curType = scanTokType;
    curStart = scanTokStart;
    curLen = scanTokLen;
    curLine = scanTokLine;
    if (curType != TOK_ERROR) break;
    errorAt(curLine);
  }
}

function consume(t: u8): void {
  if (curType == t) {
    advance();
    return;
  }
  errorAt(curLine);
}

@inline function check(t: u8): bool { return curType == t; }

function match(t: u8): bool {
  if (!check(t)) return false;
  advance();
  return true;
}

@inline function emitByte(b: u8): void { chunkWriteByte(curChunk(), b, prevLine); }
@inline function emitBytes(b1: u8, b2: u8): void { emitByte(b1); emitByte(b2); }

function emitReturn(): void {
  if (curFnType() == FN_TYPE_INITIALIZER) {
    emitBytes(OP_GET_LOCAL, 0);
  } else {
    emitByte(OP_NIL);
  }
  emitByte(OP_RETURN);
}

function makeConstant(val: u64): u8 {
  const c = chunkAddConstant(curChunk(), val);
  if (c > 255) {
    errorAt(prevLine);
    return 0;
  }
  return u8(c);
}

function emitConstant(val: u64): void {
  emitBytes(OP_CONSTANT, makeConstant(val));
}

function emitJump(instr: u8): i32 {
  emitByte(instr);
  emitByte(0xff);
  emitByte(0xff);
  return chunkCodeLen(curChunk()) - 2;
}

function patchJump(offset: i32): void {
  const cid = curChunk();
  const jump = chunkCodeLen(cid) - offset - 2;
  if (jump > 65535) errorAt(prevLine);
  chunkPatchByte(cid, offset, u8((jump >> 8) & 0xff));
  chunkPatchByte(cid, offset + 1, u8(jump & 0xff));
}

function emitLoop(loopStart: i32): void {
  emitByte(OP_LOOP);
  const offset = chunkCodeLen(curChunk()) - loopStart + 2;
  if (offset > 65535) errorAt(prevLine);
  emitByte(u8((offset >> 8) & 0xff));
  emitByte(u8(offset & 0xff));
}

function endCompiler(): i32 {
  emitReturn();
  const fnObj = curFn();
  compDepth--;
  return fnObj;
}

function beginScope(): void {
  setScopeDepth(curScopeDepth() + 1);
}

function endScope(): void {
  const sd = curScopeDepth() - 1;
  setScopeDepth(sd);
  let lc = curLocalCount();
  while (lc > 0) {
    const p = localPtr(compDepth, lc - 1);
    if (load<i32>(p + 8) <= sd) break;
    if (load<i32>(p + 12) != 0) {
      emitByte(OP_CLOSE_UPVALUE);
    } else {
      emitByte(OP_POP);
    }
    lc--;
  }
  setLocalCount(lc);
}

function sliceEq(s1: i32, l1: i32, s2: i32, l2: i32): bool {
  if (l1 != l2) return false;
  if (s1 < 0 || s2 < 0) return s1 == s2;
  for (let i: i32 = 0; i < l1; i++) {
    if (srcStr.charCodeAt(s1 + i) != srcStr.charCodeAt(s2 + i)) return false;
  }
  return true;
}

function identifierConstant(start: i32, len: i32): u8 {
  const sObj = internSourceString(srcStr, start, len);
  if (sObj < 0) {
    errorAt(prevLine);
    return 0;
  }
  return makeConstant(objVal(sObj));
}

function addLocal(start: i32, len: i32): void {
  const lc = curLocalCount();
  if (lc >= MAX_LOCALS) {
    errorAt(prevLine);
    return;
  }
  const p = localPtr(compDepth, lc);
  store<i32>(p, start);
  store<i32>(p + 4, len);
  store<i32>(p + 8, -1); // uninitialized sentinel
  store<i32>(p + 12, 0);
  setLocalCount(lc + 1);
}

function declareVariable(): void {
  if (curScopeDepth() == 0) return;
  const lc = curLocalCount();
  const sd = curScopeDepth();
  for (let i: i32 = lc - 1; i >= 0; i--) {
    const p = localPtr(compDepth, i);
    const d = load<i32>(p + 8);
    if (d != -1 && d < sd) break;
    if (sliceEq(prevStart, prevLen, load<i32>(p), load<i32>(p + 4))) {
      errorAt(prevLine);
    }
  }
  addLocal(prevStart, prevLen);
}

function markInitialized(): void {
  if (curScopeDepth() == 0) return;
  const p = localPtr(compDepth, curLocalCount() - 1);
  store<i32>(p + 8, curScopeDepth());
}

function parseVariable(): u8 {
  consume(TOK_IDENTIFIER);
  declareVariable();
  if (curScopeDepth() > 0) return 0;
  return identifierConstant(prevStart, prevLen);
}

function defineVariable(globalIdx: u8): void {
  if (curScopeDepth() > 0) {
    markInitialized();
    return;
  }
  emitBytes(OP_DEFINE_GLOBAL, globalIdx);
}

function resolveLocal(cIdx: i32, nameStart: i32, nameLen: i32): i32 {
  const lc = load<i32>(COMP_META + <usize>(cIdx * 16 + 8));
  for (let i: i32 = lc - 1; i >= 0; i--) {
    const p = localPtr(cIdx, i);
    if (sliceEq(nameStart, nameLen, load<i32>(p), load<i32>(p + 4))) {
      if (load<i32>(p + 8) == -1) errorAt(prevLine);
      return i;
    }
  }
  return -1;
}

function addUpvalue(cIdx: i32, index: u8, isLocal: bool): i32 {
  const fnObj = load<i32>(COMP_META + <usize>(cIdx * 16));
  const uvCount = objGetB(fnObj);
  for (let i: i32 = 0; i < uvCount; i++) {
    const p = upvalPtr(cIdx, i);
    if (load<i32>(p) == i32(index) && (load<i32>(p + 4) != 0) == isLocal) {
      return i;
    }
  }
  if (uvCount >= MAX_UPVALUES) {
    errorAt(prevLine);
    return 0;
  }
  const p = upvalPtr(cIdx, uvCount);
  store<i32>(p, i32(index));
  store<i32>(p + 4, isLocal ? 1 : 0);
  objSetB(fnObj, uvCount + 1);
  return uvCount;
}

function resolveUpvalue(cIdx: i32, nameStart: i32, nameLen: i32): i32 {
  if (cIdx <= 0) return -1;
  const local = resolveLocal(cIdx - 1, nameStart, nameLen);
  if (local != -1) {
    const lp = localPtr(cIdx - 1, local);
    store<i32>(lp + 12, 1); // isCaptured = true
    return addUpvalue(cIdx, u8(local), true);
  }
  const upvalue = resolveUpvalue(cIdx - 1, nameStart, nameLen);
  if (upvalue != -1) {
    return addUpvalue(cIdx, u8(upvalue), false);
  }
  return -1;
}

function namedVariable(nameStart: i32, nameLen: i32, canAssign: bool): void {
  let getOp: u8 = OP_GET_LOCAL;
  let setOp: u8 = OP_SET_LOCAL;
  let arg: i32 = resolveLocal(compDepth, nameStart, nameLen);
  if (arg == -1) {
    arg = resolveUpvalue(compDepth, nameStart, nameLen);
    if (arg != -1) {
      getOp = OP_GET_UPVALUE;
      setOp = OP_SET_UPVALUE;
    } else {
      arg = i32(identifierConstant(nameStart, nameLen));
      getOp = OP_GET_GLOBAL;
      setOp = OP_SET_GLOBAL;
    }
  }

  if (canAssign && match(TOK_EQUAL)) {
    expression();
    emitBytes(setOp, u8(arg));
  } else {
    emitBytes(getOp, u8(arg));
  }
}

function parseNumberVal(): f64 {
  let i: i32 = prevStart;
  const end: i32 = prevStart + prevLen;
  let intPart: f64 = 0.0;
  while (i < end) {
    const c = srcStr.charCodeAt(i);
    if (c == 46) break;
    intPart = intPart * 10.0 + f64(c - 48);
    i++;
  }
  if (i < end && srcStr.charCodeAt(i) == 46) {
    i++;
    let frac: f64 = 0.0;
    let div: f64 = 1.0;
    while (i < end) {
      const c = srcStr.charCodeAt(i);
      frac = frac * 10.0 + f64(c - 48);
      div *= 10.0;
      i++;
    }
    return intPart + frac / div;
  }
  return intPart;
}

function argumentList(): u8 {
  let argCount: u8 = 0;
  if (!check(TOK_RIGHT_PAREN)) {
    do {
      expression();
      if (argCount == 255) errorAt(prevLine);
      argCount++;
    } while (match(TOK_COMMA));
  }
  consume(TOK_RIGHT_PAREN);
  return argCount;
}

function getPrecedence(t: u8): u8 {
  if (t == TOK_LEFT_PAREN || t == TOK_DOT) return PREC_CALL;
  if (t == TOK_MINUS || t == TOK_PLUS) return PREC_TERM;
  if (t == TOK_SLASH || t == TOK_STAR) return PREC_FACTOR;
  if (t == TOK_BANG_EQUAL || t == TOK_EQUAL_EQUAL) return PREC_EQUALITY;
  if (t == TOK_GREATER || t == TOK_GREATER_EQUAL || t == TOK_LESS || t == TOK_LESS_EQUAL) return PREC_COMPARISON;
  if (t == TOK_AND) return PREC_AND;
  if (t == TOK_OR) return PREC_OR;
  return PREC_NONE;
}

function parsePrefix(t: u8, canAssign: bool): void {
  if (t == TOK_LEFT_PAREN) {
    expression();
    consume(TOK_RIGHT_PAREN);
  } else if (t == TOK_MINUS) {
    parsePrecedence(PREC_UNARY);
    emitByte(OP_NEGATE);
  } else if (t == TOK_BANG) {
    parsePrecedence(PREC_UNARY);
    emitByte(OP_NOT);
  } else if (t == TOK_NUMBER) {
    emitConstant(numberVal(parseNumberVal()));
  } else if (t == TOK_STRING) {
    const sObj = internSourceString(srcStr, prevStart + 1, prevLen - 2);
    emitConstant(objVal(sObj));
  } else if (t == TOK_IDENTIFIER) {
    namedVariable(prevStart, prevLen, canAssign);
  } else if (t == TOK_FALSE) {
    emitByte(OP_FALSE);
  } else if (t == TOK_TRUE) {
    emitByte(OP_TRUE);
  } else if (t == TOK_NIL) {
    emitByte(OP_NIL);
  } else if (t == TOK_THIS) {
    if (classDepth < 0) {
      errorAt(prevLine);
      return;
    }
    namedVariable(-2, 4, false);
  } else if (t == TOK_SUPER) {
    if (classDepth < 0 || load<i32>(CLASS_HAS_SUPER + <usize>(classDepth << 2)) == 0) {
      errorAt(prevLine);
    }
    consume(TOK_DOT);
    consume(TOK_IDENTIFIER);
    const nameConst = identifierConstant(prevStart, prevLen);
    namedVariable(-2, 4, false); // "this"
    if (match(TOK_LEFT_PAREN)) {
      const argCount = argumentList();
      namedVariable(-3, 5, false); // "super"
      emitBytes(OP_SUPER_INVOKE, nameConst);
      emitByte(argCount);
    } else {
      namedVariable(-3, 5, false); // "super"
      emitBytes(OP_GET_SUPER, nameConst);
    }
  } else {
    errorAt(prevLine);
  }
}

function parseInfix(t: u8, canAssign: bool): void {
  if (t == TOK_LEFT_PAREN) {
    const argCount = argumentList();
    emitBytes(OP_CALL, argCount);
  } else if (t == TOK_DOT) {
    consume(TOK_IDENTIFIER);
    const nameConst = identifierConstant(prevStart, prevLen);
    if (canAssign && match(TOK_EQUAL)) {
      expression();
      emitBytes(OP_SET_PROPERTY, nameConst);
    } else if (match(TOK_LEFT_PAREN)) {
      const argCount = argumentList();
      emitBytes(OP_INVOKE, nameConst);
      emitByte(argCount);
    } else {
      emitBytes(OP_GET_PROPERTY, nameConst);
    }
  } else if (t == TOK_AND) {
    const endJump = emitJump(OP_JUMP_IF_FALSE);
    emitByte(OP_POP);
    parsePrecedence(PREC_AND);
    patchJump(endJump);
  } else if (t == TOK_OR) {
    const elseJump = emitJump(OP_JUMP_IF_FALSE);
    const endJump = emitJump(OP_JUMP);
    patchJump(elseJump);
    emitByte(OP_POP);
    parsePrecedence(PREC_OR);
    patchJump(endJump);
  } else {
    const prec = getPrecedence(t);
    parsePrecedence(prec + 1);
    if (t == TOK_PLUS) emitByte(OP_ADD);
    else if (t == TOK_MINUS) emitByte(OP_SUBTRACT);
    else if (t == TOK_STAR) emitByte(OP_MULTIPLY);
    else if (t == TOK_SLASH) emitByte(OP_DIVIDE);
    else if (t == TOK_BANG_EQUAL) emitBytes(OP_EQUAL, OP_NOT);
    else if (t == TOK_EQUAL_EQUAL) emitByte(OP_EQUAL);
    else if (t == TOK_GREATER) emitByte(OP_GREATER);
    else if (t == TOK_GREATER_EQUAL) emitBytes(OP_LESS, OP_NOT);
    else if (t == TOK_LESS) emitByte(OP_LESS);
    else if (t == TOK_LESS_EQUAL) emitBytes(OP_GREATER, OP_NOT);
  }
}

function parsePrecedence(prec: u8): void {
  advance();
  const canAssign = prec <= PREC_ASSIGNMENT;
  parsePrefix(prevType, canAssign);

  while (prec <= getPrecedence(curType)) {
    advance();
    parseInfix(prevType, canAssign);
  }

  if (canAssign && match(TOK_EQUAL)) {
    errorAt(prevLine);
  }
}

function expression(): void {
  parsePrecedence(PREC_ASSIGNMENT);
}

function block(): void {
  while (!check(TOK_RIGHT_BRACE) && !check(TOK_EOF)) {
    declaration();
  }
  consume(TOK_RIGHT_BRACE);
}

function compileFunction(fnType: u8, nameStart: i32, nameLen: i32): void {
  pushCompiler(fnType, nameStart, nameLen);
  beginScope();

  consume(TOK_LEFT_PAREN);
  let arity: i32 = 0;
  if (!check(TOK_RIGHT_PAREN)) {
    do {
      arity++;
      if (arity > 255) errorAt(curLine);
      const constant = parseVariable();
      defineVariable(constant);
    } while (match(TOK_COMMA));
  }
  objSetA(curFn(), arity);
  consume(TOK_RIGHT_PAREN);
  consume(TOK_LEFT_BRACE);
  block();

  const childDepth = compDepth;
  const uvCount = objGetB(curFn());
  const fnObj = endCompiler();
  emitBytes(OP_CLOSURE, makeConstant(objVal(fnObj)));
  for (let i: i32 = 0; i < uvCount; i++) {
    const p = upvalPtr(childDepth, i);
    emitByte(load<i32>(p + 4) != 0 ? 1 : 0);
    emitByte(u8(load<i32>(p)));
  }
}

function method(): void {
  consume(TOK_IDENTIFIER);
  const constant = identifierConstant(prevStart, prevLen);
  const isInit = prevLen == 4 &&
    srcStr.charCodeAt(prevStart) == 105 &&
    srcStr.charCodeAt(prevStart + 1) == 110 &&
    srcStr.charCodeAt(prevStart + 2) == 105 &&
    srcStr.charCodeAt(prevStart + 3) == 116;
  compileFunction(isInit ? FN_TYPE_INITIALIZER : FN_TYPE_METHOD, prevStart, prevLen);
  emitBytes(OP_METHOD, constant);
}

function classDeclaration(): void {
  consume(TOK_IDENTIFIER);
  const nameStart = prevStart;
  const nameLen = prevLen;
  const nameConstant = identifierConstant(nameStart, nameLen);
  declareVariable();
  emitBytes(OP_CLASS, nameConstant);
  defineVariable(nameConstant);

  classDepth++;
  store<i32>(CLASS_HAS_SUPER + <usize>(classDepth << 2), 0);

  if (match(TOK_LESS)) {
    consume(TOK_IDENTIFIER);
    namedVariable(prevStart, prevLen, false);
    if (sliceEq(nameStart, nameLen, prevStart, prevLen)) {
      errorAt(prevLine);
    }
    beginScope();
    addLocal(-3, 5); // "super" magic marker
    defineVariable(0);

    namedVariable(nameStart, nameLen, false);
    emitByte(OP_INHERIT);
    store<i32>(CLASS_HAS_SUPER + <usize>(classDepth << 2), 1);
  }

  namedVariable(nameStart, nameLen, false);
  consume(TOK_LEFT_BRACE);
  while (!check(TOK_RIGHT_BRACE) && !check(TOK_EOF)) {
    method();
  }
  consume(TOK_RIGHT_BRACE);
  emitByte(OP_POP);

  if (load<i32>(CLASS_HAS_SUPER + <usize>(classDepth << 2)) != 0) {
    endScope();
  }
  classDepth--;
}

function funDeclaration(): void {
  const global = parseVariable();
  markInitialized();
  compileFunction(FN_TYPE_FUNCTION, prevStart, prevLen);
  defineVariable(global);
}

function varDeclaration(): void {
  const global = parseVariable();
  if (match(TOK_EQUAL)) {
    expression();
  } else {
    emitByte(OP_NIL);
  }
  consume(TOK_SEMICOLON);
  defineVariable(global);
}

function printStatement(): void {
  expression();
  consume(TOK_SEMICOLON);
  emitByte(OP_PRINT);
}

function returnStatement(): void {
  if (curFnType() == FN_TYPE_SCRIPT) errorAt(prevLine);
  if (match(TOK_SEMICOLON)) {
    emitReturn();
  } else {
    if (curFnType() == FN_TYPE_INITIALIZER) errorAt(prevLine);
    expression();
    consume(TOK_SEMICOLON);
    emitByte(OP_RETURN);
  }
}

function ifStatement(): void {
  consume(TOK_LEFT_PAREN);
  expression();
  consume(TOK_RIGHT_PAREN);

  const thenJump = emitJump(OP_JUMP_IF_FALSE);
  emitByte(OP_POP);
  statement();

  const elseJump = emitJump(OP_JUMP);
  patchJump(thenJump);
  emitByte(OP_POP);

  if (match(TOK_ELSE)) statement();
  patchJump(elseJump);
}

function whileStatement(): void {
  const loopStart = chunkCodeLen(curChunk());
  consume(TOK_LEFT_PAREN);
  expression();
  consume(TOK_RIGHT_PAREN);

  const exitJump = emitJump(OP_JUMP_IF_FALSE);
  emitByte(OP_POP);
  statement();
  emitLoop(loopStart);

  patchJump(exitJump);
  emitByte(OP_POP);
}

function forStatement(): void {
  beginScope();
  consume(TOK_LEFT_PAREN);
  if (match(TOK_SEMICOLON)) {
    // no initializer
  } else if (match(TOK_VAR)) {
    varDeclaration();
  } else {
    expression();
    consume(TOK_SEMICOLON);
    emitByte(OP_POP);
  }

  let loopStart = chunkCodeLen(curChunk());
  let exitJump: i32 = -1;
  if (!match(TOK_SEMICOLON)) {
    expression();
    consume(TOK_SEMICOLON);
    exitJump = emitJump(OP_JUMP_IF_FALSE);
    emitByte(OP_POP);
  }

  if (!match(TOK_RIGHT_PAREN)) {
    const bodyJump = emitJump(OP_JUMP);
    const incrementStart = chunkCodeLen(curChunk());
    expression();
    emitByte(OP_POP);
    consume(TOK_RIGHT_PAREN);

    emitLoop(loopStart);
    loopStart = incrementStart;
    patchJump(bodyJump);
  }

  statement();
  emitLoop(loopStart);

  if (exitJump != -1) {
    patchJump(exitJump);
    emitByte(OP_POP);
  }
  endScope();
}

function expressionStatement(): void {
  expression();
  consume(TOK_SEMICOLON);
  emitByte(OP_POP);
}

function statement(): void {
  if (match(TOK_PRINT)) {
    printStatement();
  } else if (match(TOK_FOR)) {
    forStatement();
  } else if (match(TOK_IF)) {
    ifStatement();
  } else if (match(TOK_RETURN)) {
    returnStatement();
  } else if (match(TOK_WHILE)) {
    whileStatement();
  } else if (match(TOK_LEFT_BRACE)) {
    beginScope();
    block();
    endScope();
  } else {
    expressionStatement();
  }
}

function synchronize(): void {
  panicMode = false;
  while (curType != TOK_EOF) {
    if (prevType == TOK_SEMICOLON) return;
    if (
      curType == TOK_CLASS ||
      curType == TOK_FUN ||
      curType == TOK_VAR ||
      curType == TOK_FOR ||
      curType == TOK_IF ||
      curType == TOK_WHILE ||
      curType == TOK_PRINT ||
      curType == TOK_RETURN
    ) {
      return;
    }
    advance();
  }
}

function declaration(): void {
  if (match(TOK_CLASS)) {
    classDeclaration();
  } else if (match(TOK_FUN)) {
    funDeclaration();
  } else if (match(TOK_VAR)) {
    varDeclaration();
  } else {
    statement();
  }
  if (panicMode) synchronize();
}

export function compileLox(source: string): i32 {
  compDepth = -1;
  classDepth = -1;
  hadCompileError = false;
  panicMode = false;
  initScanner(source);
  pushCompiler(FN_TYPE_SCRIPT, 0, 0);
  advance();
  while (!match(TOK_EOF)) {
    declaration();
  }
  const fnObj = endCompiler();
  return hadCompileError ? -1 : fnObj;
}
