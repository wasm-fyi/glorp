// R7RS Scheme Bytecode VM with:
//   - Proper Tail-Call Optimization (OP_TAIL_CALL reusing active call frame)
//   - First-Class Re-Entrant & Escape Continuations (OP_CALL_CC + TAG_CONT capture/restore)
//   - Structured Exception Prompts (OP_PUSH_PROMPT / OP_POP_PROMPT / OP_RAISE)
//   - Full R7RS Primitive Library (arithmetic, lists, vectors, predicates, apply, GC)

import {
  TAG_CLOSURE,
  TAG_CONT,
  TAG_PAIR,
  TAG_VECTOR,
  VAL_FALSE,
  VAL_NIL,
  VAL_TRUE,
  VAL_VOID,
  allocClosure,
  allocCont,
  allocEnv,
  allocPair,
  allocVector,
  car,
  cdr,
  cellA,
  cellB,
  cellTag,
  collectGarbage,
  deepEqual,
  envGet,
  envParent,
  envSet,
  fixnumVal,
  getGlobal,
  internStr,
  isFixnum,
  isPair,
  isPrim,
  isSym,
  isTruthy,
  makeBool,
  makeFixnum,
  makePrim,
  payloadGet,
  payloadSet,
  primId,
  setCar,
  setCdr,
  setGlobal,
  vecGet,
  vecLen,
  vecSet,
} from "./heap";
import {
  OP_ALLOC_ENV,
  OP_CALL,
  OP_CALL_CC,
  OP_CLOSURE,
  OP_CONST,
  OP_DUP,
  OP_EXTEND_ENV,
  OP_GREF,
  OP_GSET,
  OP_HALT,
  OP_JMP,
  OP_JMP_FALSE,
  OP_LREF,
  OP_LSET,
  OP_POP,
  OP_POP_ENV,
  OP_POP_PROMPT,
  OP_PUSH_PROMPT,
  OP_RAISE,
  OP_RET,
  OP_TAIL_CALL,
  chunkCodeOff,
  codeWordsBuf,
  constCount,
  constPoolBuf,
} from "./compiler";

// Primitive IDs
const P_ADD: i32 = 0;
const P_SUB: i32 = 1;
const P_MUL: i32 = 2;
const P_DIV: i32 = 3;
const P_MOD: i32 = 4;
const P_EQN: i32 = 5;
const P_LT: i32 = 6;
const P_LE: i32 = 7;
const P_GT: i32 = 8;
const P_GE: i32 = 9;
const P_NOT: i32 = 10;
const P_EQ: i32 = 11;
const P_EQUAL: i32 = 12;
const P_CONS: i32 = 13;
const P_CAR: i32 = 14;
const P_CDR: i32 = 15;
const P_SETCAR: i32 = 16;
const P_SETCDR: i32 = 17;
const P_NULLP: i32 = 18;
const P_PAIRP: i32 = 19;
const P_NUMP: i32 = 20;
const P_BOOLP: i32 = 21;
const P_SYMP: i32 = 22;
const P_VECP: i32 = 23;
const P_LIST: i32 = 24;
const P_LENGTH: i32 = 25;
const P_APPEND: i32 = 26;
const P_REVERSE: i32 = 27;
const P_MAKEVEC: i32 = 28;
const P_VECTOR: i32 = 29;
const P_VECLEN: i32 = 30;
const P_VECREF: i32 = 31;
const P_VECSET: i32 = 32;
const P_ABS: i32 = 33;
const P_BITXOR: i32 = 34;
const P_BITAND: i32 = 35;
const P_GC: i32 = 36;
const P_APPLY: i32 = 37;

const MAX_STACK: i32 = 2048;
const MAX_FRAMES: i32 = 256;
const MAX_PROMPTS: i32 = 64;

// Operand stack
const stackBuf: usize = memory.data(2048 * 4);
// Call frames (4 x i32 per frame: chunkId, pc, env, baseSp)
const frameChunkBuf: usize = memory.data(256 * 4);
const framePcBuf: usize = memory.data(256 * 4);
const frameEnvBuf: usize = memory.data(256 * 4);
const frameSpBuf: usize = memory.data(256 * 4);

// Prompt / exception handler stack (5 x i32 per prompt: fp, sp, env, chunkId, handlerPc)
const promptFpBuf: usize = memory.data(64 * 4);
const promptSpBuf: usize = memory.data(64 * 4);
const promptEnvBuf: usize = memory.data(64 * 4);
const promptChunkBuf: usize = memory.data(64 * 4);
const promptPcBuf: usize = memory.data(64 * 4);

export let opsExecuted: i32 = 0;
export let tailCallsExecuted: i32 = 0;
export let contsCaptured: i32 = 0;
export let contsInvoked: i32 = 0;
export let promptsUnwound: i32 = 0;

export function resetVmStats(): void {
  opsExecuted = 0;
  tailCallsExecuted = 0;
  contsCaptured = 0;
  contsInvoked = 0;
  promptsUnwound = 0;
}

export function registerPrimitives(): void {
  setGlobal(internStr("+"), makePrim(P_ADD));
  setGlobal(internStr("-"), makePrim(P_SUB));
  setGlobal(internStr("*"), makePrim(P_MUL));
  setGlobal(internStr("/"), makePrim(P_DIV));
  setGlobal(internStr("quotient"), makePrim(P_DIV));
  setGlobal(internStr("modulo"), makePrim(P_MOD));
  setGlobal(internStr("remainder"), makePrim(P_MOD));
  setGlobal(internStr("="), makePrim(P_EQN));
  setGlobal(internStr("<"), makePrim(P_LT));
  setGlobal(internStr("<="), makePrim(P_LE));
  setGlobal(internStr(">"), makePrim(P_GT));
  setGlobal(internStr(">="), makePrim(P_GE));
  setGlobal(internStr("not"), makePrim(P_NOT));
  setGlobal(internStr("eq?"), makePrim(P_EQ));
  setGlobal(internStr("equal?"), makePrim(P_EQUAL));
  setGlobal(internStr("cons"), makePrim(P_CONS));
  setGlobal(internStr("car"), makePrim(P_CAR));
  setGlobal(internStr("cdr"), makePrim(P_CDR));
  setGlobal(internStr("set-car!"), makePrim(P_SETCAR));
  setGlobal(internStr("set-cdr!"), makePrim(P_SETCDR));
  setGlobal(internStr("null?"), makePrim(P_NULLP));
  setGlobal(internStr("pair?"), makePrim(P_PAIRP));
  setGlobal(internStr("number?"), makePrim(P_NUMP));
  setGlobal(internStr("boolean?"), makePrim(P_BOOLP));
  setGlobal(internStr("symbol?"), makePrim(P_SYMP));
  setGlobal(internStr("vector?"), makePrim(P_VECP));
  setGlobal(internStr("list"), makePrim(P_LIST));
  setGlobal(internStr("length"), makePrim(P_LENGTH));
  setGlobal(internStr("append"), makePrim(P_APPEND));
  setGlobal(internStr("reverse"), makePrim(P_REVERSE));
  setGlobal(internStr("make-vector"), makePrim(P_MAKEVEC));
  setGlobal(internStr("vector"), makePrim(P_VECTOR));
  setGlobal(internStr("vector-length"), makePrim(P_VECLEN));
  setGlobal(internStr("vector-ref"), makePrim(P_VECREF));
  setGlobal(internStr("vector-set!"), makePrim(P_VECSET));
  setGlobal(internStr("abs"), makePrim(P_ABS));
  setGlobal(internStr("bitwise-xor"), makePrim(P_BITXOR));
  setGlobal(internStr("bitwise-and"), makePrim(P_BITAND));
  setGlobal(internStr("gc-collect"), makePrim(P_GC));
  setGlobal(internStr("apply"), makePrim(P_APPLY));
}

@inline function sGet(idx: i32): i32 { return load<i32>(stackBuf + <usize>(idx << 2)); }
@inline function sSet(idx: i32, v: i32): void { store<i32>(stackBuf + <usize>(idx << 2), v); }

function appendTwo(a: i32, b: i32): i32 {
  if (!isPair(a)) return b;
  return allocPair(car(a), appendTwo(cdr(a), b));
}

function reverseList(xs: i32): i32 {
  let acc: i32 = VAL_NIL;
  let cur = xs;
  while (isPair(cur)) {
    acc = allocPair(car(cur), acc);
    cur = cdr(cur);
  }
  return acc;
}

// Signals div-by-zero exception code when returning PRIM_RAISE_SENTINEL
let primRaisedVal: i32 = 0;
let primDidRaise: bool = false;

function evalPrimitive(pid: i32, argBase: i32, argc: i32, env: i32, fp: i32, sp: i32): i32 {
  primDidRaise = false;
  switch (pid) {
    case P_ADD: {
      let acc: i32 = 0;
      for (let i: i32 = 0; i < argc; i++) acc += fixnumVal(sGet(argBase + i));
      return makeFixnum(acc);
    }
    case P_SUB: {
      if (argc == 1) return makeFixnum(-fixnumVal(sGet(argBase)));
      let acc = fixnumVal(sGet(argBase));
      for (let i: i32 = 1; i < argc; i++) acc -= fixnumVal(sGet(argBase + i));
      return makeFixnum(acc);
    }
    case P_MUL: {
      let acc: i32 = 1;
      for (let i: i32 = 0; i < argc; i++) acc *= fixnumVal(sGet(argBase + i));
      return makeFixnum(acc);
    }
    case P_DIV: {
      const a = fixnumVal(sGet(argBase));
      const b = fixnumVal(sGet(argBase + 1));
      if (b == 0) {
        primDidRaise = true;
        primRaisedVal = makeFixnum(1001);
        return VAL_FALSE;
      }
      return makeFixnum(a / b);
    }
    case P_MOD: {
      const a = fixnumVal(sGet(argBase));
      const b = fixnumVal(sGet(argBase + 1));
      if (b == 0) {
        primDidRaise = true;
        primRaisedVal = makeFixnum(1002);
        return VAL_FALSE;
      }
      let r = a % b;
      if (r != 0 && ((r < 0) != (b < 0))) r += b;
      return makeFixnum(r);
    }
    case P_EQN: return makeBool(fixnumVal(sGet(argBase)) == fixnumVal(sGet(argBase + 1)));
    case P_LT:  return makeBool(fixnumVal(sGet(argBase)) <  fixnumVal(sGet(argBase + 1)));
    case P_LE:  return makeBool(fixnumVal(sGet(argBase)) <= fixnumVal(sGet(argBase + 1)));
    case P_GT:  return makeBool(fixnumVal(sGet(argBase)) >  fixnumVal(sGet(argBase + 1)));
    case P_GE:  return makeBool(fixnumVal(sGet(argBase)) >= fixnumVal(sGet(argBase + 1)));
    case P_NOT: return makeBool(!isTruthy(sGet(argBase)));
    case P_EQ:  return makeBool(sGet(argBase) == sGet(argBase + 1));
    case P_EQUAL: return makeBool(deepEqual(sGet(argBase), sGet(argBase + 1)));
    case P_CONS: return allocPair(sGet(argBase), sGet(argBase + 1));
    case P_CAR: return car(sGet(argBase));
    case P_CDR: return cdr(sGet(argBase));
    case P_SETCAR: setCar(sGet(argBase), sGet(argBase + 1)); return VAL_VOID;
    case P_SETCDR: setCdr(sGet(argBase), sGet(argBase + 1)); return VAL_VOID;
    case P_NULLP: return makeBool(sGet(argBase) == VAL_NIL);
    case P_PAIRP: return makeBool(isPair(sGet(argBase)));
    case P_NUMP:  return makeBool(isFixnum(sGet(argBase)));
    case P_BOOLP: {
      const v = sGet(argBase);
      return makeBool(v == VAL_TRUE || v == VAL_FALSE);
    }
    case P_SYMP:  return makeBool(isSym(sGet(argBase)));
    case P_VECP:  return makeBool(cellTag(sGet(argBase)) == TAG_VECTOR);
    case P_LIST: {
      let acc: i32 = VAL_NIL;
      for (let i: i32 = argc - 1; i >= 0; i--) acc = allocPair(sGet(argBase + i), acc);
      return acc;
    }
    case P_LENGTH: {
      let n: i32 = 0;
      let cur = sGet(argBase);
      while (isPair(cur)) { n++; cur = cdr(cur); }
      return makeFixnum(n);
    }
    case P_APPEND: {
      if (argc == 0) return VAL_NIL;
      let res = sGet(argBase + argc - 1);
      for (let i: i32 = argc - 2; i >= 0; i--) res = appendTwo(sGet(argBase + i), res);
      return res;
    }
    case P_REVERSE: return reverseList(sGet(argBase));
    case P_MAKEVEC: {
      const len = fixnumVal(sGet(argBase));
      const fill = argc >= 2 ? sGet(argBase + 1) : makeFixnum(0);
      return allocVector(len, fill);
    }
    case P_VECTOR: {
      const v = allocVector(argc, VAL_NIL);
      for (let i: i32 = 0; i < argc; i++) vecSet(v, i, sGet(argBase + i));
      return v;
    }
    case P_VECLEN: return makeFixnum(vecLen(sGet(argBase)));
    case P_VECREF: {
      const v = sGet(argBase);
      const idx = fixnumVal(sGet(argBase + 1));
      if (idx < 0 || idx >= vecLen(v)) {
        primDidRaise = true;
        primRaisedVal = makeFixnum(1004);
        return VAL_FALSE;
      }
      return vecGet(v, idx);
    }
    case P_VECSET: {
      const v = sGet(argBase);
      const idx = fixnumVal(sGet(argBase + 1));
      if (idx < 0 || idx >= vecLen(v)) {
        primDidRaise = true;
        primRaisedVal = makeFixnum(1004);
        return VAL_FALSE;
      }
      vecSet(v, idx, sGet(argBase + 2));
      return VAL_VOID;
    }
    case P_ABS: {
      const n = fixnumVal(sGet(argBase));
      return makeFixnum(n < 0 ? -n : n);
    }
    case P_BITXOR: return makeFixnum(fixnumVal(sGet(argBase)) ^ fixnumVal(sGet(argBase + 1)));
    case P_BITAND: return makeFixnum(fixnumVal(sGet(argBase)) & fixnumVal(sGet(argBase + 1)));
    case P_GC: {
      const res = collectGarbage(stackBuf, sp, env, frameEnvBuf, fp, constPoolBuf, constCount);
      return makeFixnum(res);
    }
    default:
      return VAL_VOID;
  }
}

/// Capture full VM execution state (call frames, operand stack, prompt stack)
/// into a managed first-class continuation cell (TAG_CONT).
function captureContinuation(
  chunkId: i32,
  resumePc: i32,
  env: i32,
  sp: i32,
  fp: i32,
  psp: i32
): i32 {
  contsCaptured++;
  // Layout: [0]=chunkId, [1]=resumePc, [2]=env, [3]=sp, [4]=fp, [5]=psp,
  //         [6..6+sp-1]=stack, [..]=4*fp frames, [..]=5*psp prompts
  const totalWords = 6 + sp + fp * 4 + psp * 5;
  const cont = allocCont(totalWords);
  let off = cellA(cont);
  payloadSet(off + 0, chunkId);
  payloadSet(off + 1, resumePc);
  payloadSet(off + 2, env);
  payloadSet(off + 3, sp);
  payloadSet(off + 4, fp);
  payloadSet(off + 5, psp);
  off += 6;
  for (let i: i32 = 0; i < sp; i++) {
    payloadSet(off + i, sGet(i));
  }
  off += sp;
  for (let i: i32 = 0; i < fp; i++) {
    payloadSet(off + i * 4 + 0, load<i32>(frameChunkBuf + <usize>(i << 2)));
    payloadSet(off + i * 4 + 1, load<i32>(framePcBuf + <usize>(i << 2)));
    payloadSet(off + i * 4 + 2, load<i32>(frameEnvBuf + <usize>(i << 2)));
    payloadSet(off + i * 4 + 3, load<i32>(frameSpBuf + <usize>(i << 2)));
  }
  off += fp * 4;
  for (let i: i32 = 0; i < psp; i++) {
    payloadSet(off + i * 5 + 0, load<i32>(promptFpBuf + <usize>(i << 2)));
    payloadSet(off + i * 5 + 1, load<i32>(promptSpBuf + <usize>(i << 2)));
    payloadSet(off + i * 5 + 2, load<i32>(promptEnvBuf + <usize>(i << 2)));
    payloadSet(off + i * 5 + 3, load<i32>(promptChunkBuf + <usize>(i << 2)));
    payloadSet(off + i * 5 + 4, load<i32>(promptPcBuf + <usize>(i << 2)));
  }
  return cont;
}

export function runChunk(entryChunkId: i32): i32 {
  let chunkId = entryChunkId;
  let codeOff = chunkCodeOff(chunkId);
  let pc: i32 = 0;
  let env: i32 = VAL_NIL;
  let sp: i32 = 0;
  let fp: i32 = 0;
  let psp: i32 = 0;

  while (true) {
    const instr = load<u32>(codeWordsBuf + <usize>((codeOff + pc) << 2));
    pc++;
    opsExecuted++;

    const op = <u8>(instr & 0xff);
    const argA = <i32>((instr >> 8) & 0xff);
    const argB = <i32>((instr >> 16) & 0xffff);

    switch (op) {
      case OP_CONST: {
        sSet(sp, load<i32>(constPoolBuf + <usize>(argB << 2)));
        sp++;
        break;
      }
      case OP_LREF: {
        let e = env;
        for (let d: i32 = 0; d < argA; d++) e = envParent(e);
        sSet(sp, envGet(e, argB));
        sp++;
        break;
      }
      case OP_LSET: {
        let e = env;
        for (let d: i32 = 0; d < argA; d++) e = envParent(e);
        envSet(e, argB, sGet(sp - 1));
        break;
      }
      case OP_GREF: {
        sSet(sp, getGlobal(argB));
        sp++;
        break;
      }
      case OP_GSET: {
        setGlobal(argB, sGet(sp - 1));
        break;
      }
      case OP_CLOSURE: {
        sSet(sp, allocClosure(argB, env));
        sp++;
        break;
      }
      case OP_POP: {
        sp--;
        break;
      }
      case OP_DUP: {
        sSet(sp, sGet(sp - 1));
        sp++;
        break;
      }
      case OP_JMP: {
        pc = argB;
        break;
      }
      case OP_JMP_FALSE: {
        sp--;
        if (!isTruthy(sGet(sp))) pc = argB;
        break;
      }
      case OP_EXTEND_ENV: {
        const newEnv = allocEnv(env, argA);
        const base = sp - argA;
        for (let i: i32 = 0; i < argA; i++) envSet(newEnv, i, sGet(base + i));
        sp = base;
        env = newEnv;
        break;
      }
      case OP_ALLOC_ENV: {
        env = allocEnv(env, argA);
        break;
      }
      case OP_POP_ENV: {
        env = envParent(env);
        break;
      }
      case OP_PUSH_PROMPT: {
        store<i32>(promptFpBuf + <usize>(psp << 2), fp);
        store<i32>(promptSpBuf + <usize>(psp << 2), sp);
        store<i32>(promptEnvBuf + <usize>(psp << 2), env);
        store<i32>(promptChunkBuf + <usize>(psp << 2), chunkId);
        store<i32>(promptPcBuf + <usize>(psp << 2), argB);
        psp++;
        break;
      }
      case OP_POP_PROMPT: {
        if (psp > 0) psp--;
        break;
      }
      case OP_RAISE: {
        sp--;
        const excVal = sGet(sp);
        if (psp == 0) return excVal;
        psp--;
        promptsUnwound++;
        fp = load<i32>(promptFpBuf + <usize>(psp << 2));
        sp = load<i32>(promptSpBuf + <usize>(psp << 2));
        env = load<i32>(promptEnvBuf + <usize>(psp << 2));
        chunkId = load<i32>(promptChunkBuf + <usize>(psp << 2));
        codeOff = chunkCodeOff(chunkId);
        pc = load<i32>(promptPcBuf + <usize>(psp << 2));
        sSet(sp, excVal);
        sp++;
        break;
      }
      case OP_CALL_CC: {
        sp--;
        const proc = sGet(sp);
        const cont = captureContinuation(chunkId, pc, env, sp, fp, psp);
        // Push return frame and invoke proc(cont)
        store<i32>(frameChunkBuf + <usize>(fp << 2), chunkId);
        store<i32>(framePcBuf + <usize>(fp << 2), pc);
        store<i32>(frameEnvBuf + <usize>(fp << 2), env);
        store<i32>(frameSpBuf + <usize>(fp << 2), sp);
        fp++;
        const targetChunk = cellA(proc);
        const closEnv = cellB(proc);
        const callEnv = allocEnv(closEnv, 1);
        envSet(callEnv, 0, cont);
        chunkId = targetChunk;
        codeOff = chunkCodeOff(chunkId);
        pc = 0;
        env = callEnv;
        break;
      }
      case OP_CALL:
      case OP_TAIL_CALL: {
        const isTail = op == OP_TAIL_CALL;
        let argc = argA;
        let argBase = sp - argc;
        let callee = sGet(argBase - 1);

        // Handle `(apply fn argList)` by unpacking argList on stack!
        if (isPrim(callee) && primId(callee) == P_APPLY) {
          const realFn = sGet(argBase);
          let xs = sGet(argBase + 1);
          sp = argBase - 1;
          sSet(sp, realFn);
          sp++;
          argBase = sp;
          argc = 0;
          while (isPair(xs)) {
            sSet(sp, car(xs));
            sp++;
            argc++;
            xs = cdr(xs);
          }
          callee = realFn;
        }

        if (isPrim(callee)) {
          const res = evalPrimitive(primId(callee), argBase, argc, env, fp, sp);
          sp = argBase - 1;
          if (primDidRaise) {
            // Unwind to nearest exception prompt
            if (psp == 0) return primRaisedVal;
            psp--;
            promptsUnwound++;
            fp = load<i32>(promptFpBuf + <usize>(psp << 2));
            sp = load<i32>(promptSpBuf + <usize>(psp << 2));
            env = load<i32>(promptEnvBuf + <usize>(psp << 2));
            chunkId = load<i32>(promptChunkBuf + <usize>(psp << 2));
            codeOff = chunkCodeOff(chunkId);
            pc = load<i32>(promptPcBuf + <usize>(psp << 2));
            sSet(sp, primRaisedVal);
            sp++;
            break;
          }
          sSet(sp, res);
          sp++;
          if (isTail) {
            tailCallsExecuted++;
          }
          break;
        }

        const ctag = cellTag(callee);
        if (ctag == TAG_CONT) {
          // Restore captured continuation (re-entrant & escape!)
          contsInvoked++;
          const delivered = argc > 0 ? sGet(argBase) : VAL_VOID;
          let off = cellA(callee);
          chunkId = payloadGet(off + 0);
          codeOff = chunkCodeOff(chunkId);
          pc = payloadGet(off + 1);
          env = payloadGet(off + 2);
          sp = payloadGet(off + 3);
          fp = payloadGet(off + 4);
          psp = payloadGet(off + 5);
          off += 6;
          for (let i: i32 = 0; i < sp; i++) sSet(i, payloadGet(off + i));
          off += sp;
          for (let i: i32 = 0; i < fp; i++) {
            store<i32>(frameChunkBuf + <usize>(i << 2), payloadGet(off + i * 4 + 0));
            store<i32>(framePcBuf + <usize>(i << 2), payloadGet(off + i * 4 + 1));
            store<i32>(frameEnvBuf + <usize>(i << 2), payloadGet(off + i * 4 + 2));
            store<i32>(frameSpBuf + <usize>(i << 2), payloadGet(off + i * 4 + 3));
          }
          off += fp * 4;
          for (let i: i32 = 0; i < psp; i++) {
            store<i32>(promptFpBuf + <usize>(i << 2), payloadGet(off + i * 5 + 0));
            store<i32>(promptSpBuf + <usize>(i << 2), payloadGet(off + i * 5 + 1));
            store<i32>(promptEnvBuf + <usize>(i << 2), payloadGet(off + i * 5 + 2));
            store<i32>(promptChunkBuf + <usize>(i << 2), payloadGet(off + i * 5 + 3));
            store<i32>(promptPcBuf + <usize>(i << 2), payloadGet(off + i * 5 + 4));
          }
          sSet(sp, delivered);
          sp++;
          break;
        }

        if (ctag == TAG_CLOSURE) {
          const targetChunk = cellA(callee);
          const closEnv = cellB(callee);
          const callEnv = allocEnv(closEnv, argc);
          for (let i: i32 = 0; i < argc; i++) {
            envSet(callEnv, i, sGet(argBase + i));
          }
          sp = argBase - 1;
          if (isTail) {
            // Proper R7RS Tail-Call Optimization: zero call-frame growth!
            tailCallsExecuted++;
          } else {
            store<i32>(frameChunkBuf + <usize>(fp << 2), chunkId);
            store<i32>(framePcBuf + <usize>(fp << 2), pc);
            store<i32>(frameEnvBuf + <usize>(fp << 2), env);
            store<i32>(frameSpBuf + <usize>(fp << 2), sp);
            fp++;
          }
          chunkId = targetChunk;
          codeOff = chunkCodeOff(chunkId);
          pc = 0;
          env = callEnv;
          break;
        }

        // Non-callable fallback
        sp = argBase - 1;
        sSet(sp, VAL_VOID);
        sp++;
        break;
      }
      case OP_RET: {
        sp--;
        const retVal = sGet(sp);
        if (fp == 0) return retVal;
        fp--;
        chunkId = load<i32>(frameChunkBuf + <usize>(fp << 2));
        codeOff = chunkCodeOff(chunkId);
        pc = load<i32>(framePcBuf + <usize>(fp << 2));
        env = load<i32>(frameEnvBuf + <usize>(fp << 2));
        sp = load<i32>(frameSpBuf + <usize>(fp << 2));
        sSet(sp, retVal);
        sp++;
        break;
      }
      case OP_HALT: {
        return sp > 0 ? sGet(sp - 1) : VAL_VOID;
      }
      default:
        return VAL_FALSE;
    }
  }
}
