// QuickJS-inspired Bytecode VM with Inline Shape Caches, WasmGC Objects/Closures,
// and Native Wasm 3.0 try_table / throw Exception Unwinding.

import {
  ATOM_LENGTH,
  ATOM_META,
  ATOM_POP,
  ATOM_PUSH,
  getAtomHash,
} from "./atoms";
import {
  gcArrGet,
  gcArrLen,
  gcArrSet,
  gcCallNative,
  gcClosureFn,
  gcClosureGetUpval,
  gcClosureSetUpval,
  gcExecTry,
  gcGetPropAtom,
  gcGetPropBySlot,
  gcGetShapeId,
  gcNewArray,
  gcNewClosure,
  gcNewObject,
  gcSetProp,
  gcShapeLookup,
  gcThrow,
  transitionShape,
} from "./gc_bridge";
import {
  codeBuf,
  getFnCodeLen,
  getFnCodeOff,
  getFnNLocals,
  getFnNParams,
  icBuf,
} from "./lexer_compiler";
import * as op from "./opcodes";

const MAX_STACK: i32 = 4096;
const MAX_LOCALS: i32 = 2048;
const MAX_FRAMES: i32 = 128;
const MAX_GLOBALS: i32 = 256;

const stackBuf: usize = memory.data(MAX_STACK * 8);
const localsBuf: usize = memory.data(MAX_LOCALS * 8);

// Global symbol table keyed by JSAtom
const globAtom: usize = memory.data(MAX_GLOBALS * 4);
const globVal: usize = memory.data(MAX_GLOBALS * 8);
let globCount: i32 = 0;

// Call frame descriptors (24 bytes each: fnId, codeOff, pc, lbase, sp, closureOid, didReturn, retVal)
const frFnId: usize = memory.data(MAX_FRAMES * 4);
const frCodeOff: usize = memory.data(MAX_FRAMES * 4);
const frPc: usize = memory.data(MAX_FRAMES * 4);
const frLbase: usize = memory.data(MAX_FRAMES * 4);
const frSp: usize = memory.data(MAX_FRAMES * 4);
const frClosOid: usize = memory.data(MAX_FRAMES * 4);
const frDidRet: usize = memory.data(MAX_FRAMES * 4);
const frRetVal: usize = memory.data(MAX_FRAMES * 8);

const exnOutBuf: usize = memory.data(32);

export let opsExecuted: i32 = 0;
export let icHits: i32 = 0;
export let icMisses: i32 = 0;
export let callsExecuted: i32 = 0;
export let nativeCallsExecuted: i32 = 0;

export function resetVm(): void {
  globCount = 0;
  opsExecuted = 0;
  icHits = 0;
  icMisses = 0;
  callsExecuted = 0;
  nativeCallsExecuted = 0;
}

@inline function readU8(base: i32, pc: i32): u8 {
  return load<u8>(codeBuf + <usize>(base + pc));
}
@inline function readU16(base: i32, pc: i32): i32 {
  const b0 = <i32>load<u8>(codeBuf + <usize>(base + pc));
  const b1 = <i32>load<u8>(codeBuf + <usize>(base + pc + 1));
  return b0 | (b1 << 8);
}
@inline function readI32(base: i32, pc: i32): i32 {
  const b0 = <i32>load<u8>(codeBuf + <usize>(base + pc));
  const b1 = <i32>load<u8>(codeBuf + <usize>(base + pc + 1));
  const b2 = <i32>load<u8>(codeBuf + <usize>(base + pc + 2));
  const b3 = <i32>load<u8>(codeBuf + <usize>(base + pc + 3));
  return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
}

@inline function push(sp: i32, v: u64): i32 {
  store<u64>(stackBuf + <usize>(sp << 3), v);
  return sp + 1;
}
@inline function getStack(idx: i32): u64 {
  return load<u64>(stackBuf + <usize>(idx << 3));
}
@inline function getLoc(lbase: i32, idx: i32): u64 {
  return load<u64>(localsBuf + <usize>((lbase + idx) << 3));
}
@inline function setLoc(lbase: i32, idx: i32, v: u64): void {
  store<u64>(localsBuf + <usize>((lbase + idx) << 3), v);
}

function getGlobal(atom: i32): u64 {
  for (let i = 0; i < globCount; i++) {
    if (load<i32>(globAtom + <usize>(i << 2)) == atom) {
      return load<u64>(globVal + <usize>(i << 3));
    }
  }
  return op.VAL_UNDEFINED;
}

function setGlobal(atom: i32, v: u64): void {
  for (let i = 0; i < globCount; i++) {
    if (load<i32>(globAtom + <usize>(i << 2)) == atom) {
      store<u64>(globVal + <usize>(i << 3), v);
      return;
    }
  }
  if (globCount < MAX_GLOBALS) {
    store<i32>(globAtom + <usize>(globCount << 2), atom);
    store<u64>(globVal + <usize>(globCount << 3), v);
    globCount++;
  }
}

function execGetField(objVal: u64, atom: i32, icSlot: i32): u64 {
  if (!op.isObj(objVal)) return op.VAL_UNDEFINED;
  const oid = op.valI32(objVal);
  if (atom == ATOM_LENGTH) {
    const alen = gcArrLen(oid);
    if (alen >= 0) return op.mkInt(alen);
  }
  const shapeId = gcGetShapeId(oid);
  const icPtr = icBuf + <usize>(icSlot << 4);
  if (shapeId >= 0 && load<i32>(icPtr) == shapeId) {
    icHits++;
    return gcGetPropBySlot(oid, load<i32>(icPtr + 8));
  }
  icMisses++;
  const slot = gcShapeLookup(shapeId, atom);
  if (slot >= 0) {
    store<i32>(icPtr, shapeId);
    store<i32>(icPtr + 8, slot);
    return gcGetPropBySlot(oid, slot);
  }
  return gcGetPropAtom(oid, atom);
}

function execPutField(objVal: u64, atom: i32, icSlot: i32, val: u64): void {
  if (!op.isObj(objVal)) return;
  const oid = op.valI32(objVal);
  const shapeId = gcGetShapeId(oid);
  const icPtr = icBuf + <usize>(icSlot << 4);
  if (shapeId >= 0 && load<i32>(icPtr) == shapeId) {
    icHits++;
    const nextShape = load<i32>(icPtr + 4);
    const slot = load<i32>(icPtr + 8);
    gcSetProp(oid, nextShape, slot, val);
    return;
  }
  icMisses++;
  const existing = gcShapeLookup(shapeId, atom);
  if (existing >= 0) {
    store<i32>(icPtr, shapeId);
    store<i32>(icPtr + 4, -1);
    store<i32>(icPtr + 8, existing);
    gcSetProp(oid, -1, existing, val);
    return;
  }
  const newShape = transitionShape(shapeId, atom);
  const newSlot = gcShapeLookup(newShape, atom);
  store<i32>(icPtr, shapeId);
  store<i32>(icPtr + 4, newShape);
  store<i32>(icPtr + 8, newSlot);
  gcSetProp(oid, newShape, newSlot, val);
}

function invokeCallable(
  frameIdx: i32,
  fnVal: u64,
  argc: i32,
  argBaseSp: i32
): u64 {
  if (!op.isObj(fnVal)) {
    gcThrow(2, op.mkInt(404));
    return op.VAL_UNDEFINED;
  }
  const closOid = op.valI32(fnVal);
  const fnId = gcClosureFn(closOid);
  if (fnId < 0) {
    gcThrow(2, op.mkInt(405));
    return op.VAL_UNDEFINED;
  }
  const nextFrame = frameIdx + 1;
  if (nextFrame >= MAX_FRAMES) {
    gcThrow(3, op.mkInt(500));
    return op.VAL_UNDEFINED;
  }
  callsExecuted++;
  const prevLbase = load<i32>(frLbase + <usize>(frameIdx << 2));
  const prevFnId = load<i32>(frFnId + <usize>(frameIdx << 2));
  const newLbase = prevLbase + max(getFnNLocals(prevFnId), getFnNParams(prevFnId)) + 2;
  const nParams = getFnNParams(fnId);
  const nLocals = getFnNLocals(fnId);
  for (let i = 0; i < nLocals; i++) {
    setLoc(newLbase, i, op.VAL_UNDEFINED);
  }
  for (let i = 0; i < min(argc, nParams); i++) {
    setLoc(newLbase, i, getStack(argBaseSp + i));
  }
  store<i32>(frFnId + <usize>(nextFrame << 2), fnId);
  store<i32>(frCodeOff + <usize>(nextFrame << 2), getFnCodeOff(fnId));
  store<i32>(frPc + <usize>(nextFrame << 2), 0);
  store<i32>(frLbase + <usize>(nextFrame << 2), newLbase);
  store<i32>(frSp + <usize>(nextFrame << 2), argBaseSp);
  store<i32>(frClosOid + <usize>(nextFrame << 2), closOid);
  store<i32>(frDidRet + <usize>(nextFrame << 2), 0);
  store<u64>(frRetVal + <usize>(nextFrame << 3), op.VAL_UNDEFINED);

  runFrameRange(nextFrame, getFnCodeLen(fnId));
  return load<u64>(frRetVal + <usize>(nextFrame << 3));
}

function runFrameRange(frameIdx: i32, stopPc: i32): void {
  const base = load<i32>(frCodeOff + <usize>(frameIdx << 2));
  let pc = load<i32>(frPc + <usize>(frameIdx << 2));
  const lbase = load<i32>(frLbase + <usize>(frameIdx << 2));
  let sp = load<i32>(frSp + <usize>(frameIdx << 2));
  const closOid = load<i32>(frClosOid + <usize>(frameIdx << 2));

  while (pc < stopPc) {
    const insn = readU8(base, pc);
    pc++;
    opsExecuted++;

    if (insn == op.OP_PUSH_I32) {
      sp = push(sp, op.mkInt(readI32(base, pc)));
      pc += 4;
    } else if (insn == op.OP_PUSH_ATOM) {
      sp = push(sp, op.mkAtom(readI32(base, pc)));
      pc += 4;
    } else if (insn == op.OP_UNDEFINED) {
      sp = push(sp, op.VAL_UNDEFINED);
    } else if (insn == op.OP_TRUE) {
      sp = push(sp, op.VAL_TRUE);
    } else if (insn == op.OP_FALSE) {
      sp = push(sp, op.VAL_FALSE);
    } else if (insn == op.OP_DUP) {
      sp = push(sp, getStack(sp - 1));
    } else if (insn == op.OP_DROP) {
      if (sp > 0) sp--;
    } else if (insn == op.OP_GET_LOC) {
      sp = push(sp, getLoc(lbase, readU16(base, pc)));
      pc += 2;
    } else if (insn == op.OP_SET_LOC) {
      setLoc(lbase, readU16(base, pc), getStack(sp - 1));
      pc += 2;
    } else if (insn == op.OP_GET_UPVAL) {
      const uidx = readU16(base, pc);
      pc += 2;
      sp = push(sp, closOid > 0 ? gcClosureGetUpval(closOid, uidx) : op.VAL_UNDEFINED);
    } else if (insn == op.OP_SET_UPVAL) {
      const uidx = readU16(base, pc);
      pc += 2;
      if (closOid > 0) gcClosureSetUpval(closOid, uidx, getStack(sp - 1));
    } else if (insn == op.OP_GET_GLOBAL) {
      sp = push(sp, getGlobal(readI32(base, pc)));
      pc += 4;
    } else if (insn == op.OP_SET_GLOBAL) {
      setGlobal(readI32(base, pc), getStack(sp - 1));
      pc += 4;
    } else if (insn == op.OP_OBJECT) {
      sp = push(sp, op.mkObj(gcNewObject(0)));
    } else if (insn == op.OP_ARRAY) {
      const cnt = readU16(base, pc);
      pc += 2;
      const oid = gcNewArray(cnt);
      const baseIdx = sp - cnt;
      for (let i = 0; i < cnt; i++) {
        gcArrSet(oid, i, getStack(baseIdx + i));
      }
      sp = baseIdx;
      sp = push(sp, op.mkObj(oid));
    } else if (insn == op.OP_GET_FIELD) {
      const atom = readI32(base, pc);
      const icSlot = readU16(base, pc + 4);
      pc += 6;
      const obj = getStack(sp - 1);
      store<u64>(stackBuf + <usize>((sp - 1) << 3), execGetField(obj, atom, icSlot));
    } else if (insn == op.OP_PUT_FIELD) {
      const atom = readI32(base, pc);
      const icSlot = readU16(base, pc + 4);
      pc += 6;
      const val = getStack(sp - 1);
      const obj = getStack(sp - 2);
      execPutField(obj, atom, icSlot, val);
      sp--;
      store<u64>(stackBuf + <usize>((sp - 1) << 3), val);
    } else if (insn == op.OP_GET_ELEM) {
      const idxV = getStack(sp - 1);
      const objV = getStack(sp - 2);
      sp--;
      const res = op.isObj(objV) ? gcArrGet(op.valI32(objV), op.valI32(idxV)) : op.VAL_UNDEFINED;
      store<u64>(stackBuf + <usize>((sp - 1) << 3), res);
    } else if (insn == op.OP_PUT_ELEM) {
      const val = getStack(sp - 1);
      const idxV = getStack(sp - 2);
      const objV = getStack(sp - 3);
      if (op.isObj(objV)) gcArrSet(op.valI32(objV), op.valI32(idxV), val);
      sp -= 2;
      store<u64>(stackBuf + <usize>((sp - 1) << 3), val);
    } else if (insn >= op.OP_ADD && insn <= op.OP_SAR) {
      const b = getStack(sp - 1);
      const a = getStack(sp - 2);
      sp--;
      let out: i32 = 0;
      const av = op.isAtom(a) ? <i32>getAtomHash(op.valI32(a)) : op.valI32(a);
      const bv = op.isAtom(b) ? <i32>getAtomHash(op.valI32(b)) : op.valI32(b);
      if (insn == op.OP_ADD) out = av + bv;
      else if (insn == op.OP_SUB) out = av - bv;
      else if (insn == op.OP_MUL) out = av * bv;
      else if (insn == op.OP_DIV) {
        if (bv == 0) {
          gcThrow(4, op.mkInt(-777));
        }
        out = av / bv;
      } else if (insn == op.OP_MOD) {
        if (bv == 0) {
          gcThrow(4, op.mkInt(-778));
        }
        out = av % bv;
      } else if (insn == op.OP_BITAND) out = av & bv;
      else if (insn == op.OP_BITOR) out = av | bv;
      else if (insn == op.OP_BITXOR) out = av ^ bv;
      else if (insn == op.OP_SHL) out = av << (bv & 31);
      else out = av >> (bv & 31);
      store<u64>(stackBuf + <usize>((sp - 1) << 3), op.mkInt(out));
    } else if (insn == op.OP_NEG) {
      const v = op.valI32(getStack(sp - 1));
      store<u64>(stackBuf + <usize>((sp - 1) << 3), op.mkInt(-v));
    } else if (insn == op.OP_NOT) {
      const t = op.isTruthy(getStack(sp - 1));
      store<u64>(stackBuf + <usize>((sp - 1) << 3), op.mkBool(!t));
    } else if (insn == op.OP_LT || insn == op.OP_LE || insn == op.OP_GT || insn == op.OP_GE || insn == op.OP_EQ || insn == op.OP_NEQ) {
      const b = getStack(sp - 1);
      const a = getStack(sp - 2);
      sp--;
      let res = false;
      if (insn == op.OP_LT) res = op.valI32(a) < op.valI32(b);
      else if (insn == op.OP_LE) res = op.valI32(a) <= op.valI32(b);
      else if (insn == op.OP_GT) res = op.valI32(a) > op.valI32(b);
      else if (insn == op.OP_GE) res = op.valI32(a) >= op.valI32(b);
      else if (insn == op.OP_EQ) res = a == b;
      else res = a != b;
      store<u64>(stackBuf + <usize>((sp - 1) << 3), op.mkBool(res));
    } else if (insn == op.OP_GOTO) {
      pc = readI32(base, pc);
    } else if (insn == op.OP_IF_FALSE) {
      const tgt = readI32(base, pc);
      pc += 4;
      const cond = getStack(sp - 1);
      sp--;
      if (!op.isTruthy(cond)) pc = tgt;
    } else if (insn == op.OP_CLOSURE) {
      const fnId = readU16(base, pc);
      const nUpv = readU16(base, pc + 2);
      pc += 4;
      sp = push(sp, op.mkObj(gcNewClosure(fnId, nUpv)));
    } else if (insn == op.OP_BIND_UPVAL) {
      const uidx = readU16(base, pc);
      pc += 2;
      const uval = getStack(sp - 1);
      const clos = getStack(sp - 2);
      sp--;
      if (op.isObj(clos)) gcClosureSetUpval(op.valI32(clos), uidx, uval);
    } else if (insn == op.OP_CALL) {
      const argc = readU16(base, pc);
      pc += 2;
      const fnSp = sp - argc - 1;
      const fnVal = getStack(fnSp);
      const ret = invokeCallable(frameIdx, fnVal, argc, fnSp + 1);
      sp = fnSp;
      sp = push(sp, ret);
    } else if (insn == op.OP_CALL_METHOD) {
      const mAtom = readI32(base, pc);
      const argc = readU16(base, pc + 4);
      pc += 6;
      const recvSp = sp - argc - 1;
      const recvVal = getStack(recvSp);
      let res: u64 = op.VAL_UNDEFINED;
      if (op.isObj(recvVal)) {
        const oid = op.valI32(recvVal);
        if (mAtom == ATOM_PUSH) {
          nativeCallsExecuted++;
          const arg0 = argc > 0 ? getStack(recvSp + 1) : op.VAL_UNDEFINED;
          res = gcCallNative(0, oid, 0, arg0);
        } else if (mAtom == ATOM_POP) {
          nativeCallsExecuted++;
          res = gcCallNative(1, oid, 0, 0);
        } else if (mAtom == ATOM_META) {
          nativeCallsExecuted++;
          res = gcCallNative(2, oid, 0, 0);
        } else {
          const fnVal = gcGetPropAtom(oid, mAtom);
          res = invokeCallable(frameIdx, fnVal, argc, recvSp + 1);
        }
      }
      sp = recvSp;
      sp = push(sp, res);
    } else if (insn == op.OP_TRY) {
      const endPc = readI32(base, pc);
      const catchPc = readI32(base, pc + 4);
      pc += 8;
      store<i32>(frPc + <usize>(frameIdx << 2), pc);
      store<i32>(frSp + <usize>(frameIdx << 2), sp);
      const threw = gcExecTry(frameIdx, endPc, sp, exnOutBuf);
      if (threw != 0) {
        const exnVal = load<u64>(exnOutBuf + 8);
        sp = push(sp, exnVal);
        pc = catchPc;
      } else {
        if (load<i32>(frDidRet + <usize>(frameIdx << 2)) != 0) {
          return;
        }
        pc = load<i32>(frPc + <usize>(frameIdx << 2));
        sp = load<i32>(frSp + <usize>(frameIdx << 2));
      }
    } else if (insn == op.OP_THROW) {
      const val = getStack(sp - 1);
      sp--;
      gcThrow(1, val);
    } else if (insn == op.OP_RETURN) {
      const ret = sp > 0 ? getStack(sp - 1) : op.VAL_UNDEFINED;
      store<i32>(frDidRet + <usize>(frameIdx << 2), 1);
      store<u64>(frRetVal + <usize>(frameIdx << 3), ret);
      store<i32>(frPc + <usize>(frameIdx << 2), pc);
      store<i32>(frSp + <usize>(frameIdx << 2), sp);
      return;
    }
  }
  store<i32>(frPc + <usize>(frameIdx << 2), pc);
  store<i32>(frSp + <usize>(frameIdx << 2), sp);
}

export function vmRunTryBody(frameIdx: i32, endPc: i32, sp: i32): u64 {
  store<i32>(frSp + <usize>(frameIdx << 2), sp);
  runFrameRange(frameIdx, endPc);
  return 0;
}

export function runFunction(fnId: i32): i32 {
  const nLocals = getFnNLocals(fnId);
  for (let i = 0; i < nLocals; i++) {
    setLoc(0, i, op.VAL_UNDEFINED);
  }
  store<i32>(frFnId, fnId);
  store<i32>(frCodeOff, getFnCodeOff(fnId));
  store<i32>(frPc, 0);
  store<i32>(frLbase, 0);
  store<i32>(frSp, 0);
  store<i32>(frClosOid, 0);
  store<i32>(frDidRet, 0);
  store<u64>(frRetVal, op.VAL_UNDEFINED);
  runFrameRange(0, getFnCodeLen(fnId));
  return op.valI32(load<u64>(frRetVal));
}
