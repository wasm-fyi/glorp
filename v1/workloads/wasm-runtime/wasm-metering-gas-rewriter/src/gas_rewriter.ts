import {
  OP_BLOCK,
  OP_BR,
  OP_BR_IF,
  OP_BR_TABLE,
  OP_CALL,
  OP_DROP,
  OP_ELSE,
  OP_END,
  OP_GLOBAL_GET,
  OP_GLOBAL_SET,
  OP_I32_ADD,
  OP_I32_AND,
  OP_I32_CONST,
  OP_I32_DIV_S,
  OP_I32_DIV_U,
  OP_I32_EQ,
  OP_I32_EQZ,
  OP_I32_GE_S,
  OP_I32_GE_U,
  OP_I32_GT_S,
  OP_I32_GT_U,
  OP_I32_LE_S,
  OP_I32_LE_U,
  OP_I32_LOAD,
  OP_I32_LT_S,
  OP_I32_LT_U,
  OP_I32_MUL,
  OP_I32_NE,
  OP_I32_OR,
  OP_I32_REM_S,
  OP_I32_REM_U,
  OP_I32_ROTL,
  OP_I32_ROTR,
  OP_I32_SHL,
  OP_I32_SHR_S,
  OP_I32_SHR_U,
  OP_I32_STORE,
  OP_I32_SUB,
  OP_I32_XOR,
  OP_I64_CONST,
  OP_I64_LT_U,
  OP_I64_SUB,
  OP_IF,
  OP_LOCAL_GET,
  OP_LOCAL_SET,
  OP_LOCAL_TEE,
  OP_LOOP,
  OP_NOP,
  OP_RETURN,
  OP_SELECT,
  OP_UNREACHABLE,
  opcodeGasCost,
  readLebS32,
  readLebS64,
  readLebU32,
  skipInstruction,
  writeLebS32,
  writeLebS64,
  writeLebU32,
} from "./opcodes";

export const METER_MODE_CALL: u32 = 0;
export const METER_MODE_INLINE_GLOBAL: u32 = 1;

export const MAX_INSTRS: i32 = 2048;
export const MAX_BLOCKS: i32 = 1024;
export const BUF_CAP: i32 = 32768;

// Static buffers in linear memory (zero heap allocation)
export const inBodyBuf: usize = memory.data(32768);
export const outBodyBuf: usize = memory.data(32768);
// Instruction table: 2048 * 16 bytes -> [startOff: i32, endOff: i32, op: u8, isLeader: u8, pad: u16, cost: u32]
const instrTablePtr: usize = memory.data(2048 * 16);
// Basic block table: 1024 * 16 bytes -> [firstInstr: i32, instrCount: i32, blockCost: u32, flags: u32]
const blockTablePtr: usize = memory.data(1024 * 16);
// Auxiliary scalar buffer & interpreter state
export const rewriteStatsPtr: usize = memory.data(64);
const tmpScalarPtr: usize = memory.data(32);

// Micro-interpreter state (zero-alloc)
const simStackPtr: usize = memory.data(512 * 4);
const simLocalsPtr: usize = memory.data(64 * 4);
const simMemPtr: usize = memory.data(4096);
// Control frame: 128 * 16 bytes -> [kind: u8, hasResult: u8, pad: u16, startPc: i32, elsePc: i32, endPc: i32]
const simCtrlPtr: usize = memory.data(128 * 16);
// Branch target map for fast execution: per instruction pc -> matching endPc / elsePc
const matchPcPtr: usize = memory.data(2048 * 4);
const elsePcPtr: usize = memory.data(2048 * 4);
const ctrlMatchStackPtr: usize = memory.data(256 * 4);

@inline
export function fnv64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

@inline
function setInstr(idx: i32, startOff: i32, endOff: i32, op: u8, isLeader: u8, cost: u32): void {
  const p = instrTablePtr + <usize>(idx * 16);
  store<i32>(p, startOff);
  store<i32>(p + 4, endOff);
  store<u8>(p + 8, op);
  store<u8>(p + 9, isLeader);
  store<u32>(p + 12, cost);
}

@inline
function isBlockEntryTrigger(op: u8): bool {
  return (
    op == OP_BLOCK ||
    op == OP_LOOP ||
    op == OP_IF ||
    op == OP_ELSE ||
    op == OP_END ||
    op == OP_BR ||
    op == OP_BR_IF ||
    op == OP_BR_TABLE ||
    op == OP_RETURN ||
    op == OP_UNREACHABLE
  );
}

@inline
function copyBytes(dst: usize, dstOff: i32, src: usize, srcOff: i32, len: i32): void {
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(dst + <usize>(dstOff + i), load<u8>(src + <usize>(srcOff + i)));
  }
}

// Rewrites a raw Wasm function body (beginning with locals vector, ending with function `end`)
// in `inBodyBuf[0..inLen)` and writes the metered function body into `outBodyBuf`.
// Returns rewritten byte length, or `< 0` on invalid input.
export function rewriteFunctionBody(
  inLen: i32,
  mode: u32,
  gasTargetIdx: u32
): i32 {
  if (inLen <= 1 || inLen > BUF_CAP) return -1;

  // 1. Parse locals vector header
  let cur: i32 = readLebU32(inBodyBuf, 0, inLen, tmpScalarPtr);
  if (cur < 0) return -2;
  const localDeclCount: u32 = load<u32>(tmpScalarPtr);
  if (localDeclCount > 256) return -3;
  for (let i: u32 = 0; i < localDeclCount; i++) {
    cur = readLebU32(inBodyBuf, cur, inLen, tmpScalarPtr);
    if (cur < 0 || cur >= inLen) return -4;
    cur++; // valtype byte
  }
  const localsEndOff: i32 = cur;

  // 2. Decode instruction stream & mark basic-block leaders (CFG partitioning)
  let instrCount: i32 = 0;
  let ctrlDepth: i32 = 1; // function body frame
  let nextIsLeader: bool = true;

  while (cur < inLen) {
    if (instrCount >= MAX_INSTRS) return -5;
    const op: u8 = load<u8>(inBodyBuf + <usize>cur);
    const nextOff: i32 = skipInstruction(inBodyBuf, cur, inLen);
    if (nextOff < 0) return -6;

    const cost: u32 = opcodeGasCost(op);
    setInstr(instrCount, cur, nextOff, op, nextIsLeader ? 1 : 0, cost);
    instrCount++;

    if (op == OP_BLOCK || op == OP_LOOP || op == OP_IF) {
      ctrlDepth++;
    } else if (op == OP_END) {
      ctrlDepth--;
      if (ctrlDepth == 0) {
        cur = nextOff;
        break;
      }
    }

    nextIsLeader = isBlockEntryTrigger(op);
    cur = nextOff;
  }

  if (ctrlDepth != 0 || cur != inLen) return -7;

  // 3. Build basic blocks & accumulate per-block deterministic gas costs
  let blockCount: i32 = 0;
  let curBlockStart: i32 = 0;
  let curBlockCost: u32 = 0;
  let totalStaticCost: u64 = 0;

  for (let i: i32 = 0; i < instrCount; i++) {
    const p = instrTablePtr + <usize>(i * 16);
    const isLeader = load<u8>(p + 9);
    const cost = load<u32>(p + 12);

    if (i > 0 && isLeader != 0) {
      if (blockCount >= MAX_BLOCKS) return -8;
      const bp = blockTablePtr + <usize>(blockCount * 16);
      store<i32>(bp, curBlockStart);
      store<i32>(bp + 4, i - curBlockStart);
      store<u32>(bp + 8, curBlockCost);
      store<u32>(bp + 12, 0);
      blockCount++;
      curBlockStart = i;
      curBlockCost = 0;
    }
    curBlockCost += cost;
    totalStaticCost += <u64>cost;
  }
  if (instrCount > 0) {
    if (blockCount >= MAX_BLOCKS) return -9;
    const bp = blockTablePtr + <usize>(blockCount * 16);
    store<i32>(bp, curBlockStart);
    store<i32>(bp + 4, instrCount - curBlockStart);
    store<u32>(bp + 8, curBlockCost);
    store<u32>(bp + 12, 0);
    blockCount++;
  }

  // 4. Emit rewritten body: locals + instrumented basic blocks
  let outPos: i32 = 0;
  copyBytes(outBodyBuf, 0, inBodyBuf, 0, localsEndOff);
  outPos = localsEndOff;

  let injectedChecks: u32 = 0;
  for (let b: i32 = 0; b < blockCount; b++) {
    const bp = blockTablePtr + <usize>(b * 16);
    const firstInstr = load<i32>(bp);
    const count = load<i32>(bp + 4);
    const bCost = load<u32>(bp + 8);

    // Do not inject metering into an empty/closing-only block of zero cost
    if (bCost > 0) {
      injectedChecks++;
      if (outPos + 32 >= BUF_CAP) return -10;
      if (mode == METER_MODE_CALL) {
        // i32.const <bCost>; call <gasFuncIdx>
        store<u8>(outBodyBuf + <usize>outPos, OP_I32_CONST);
        outPos++;
        outPos = writeLebS32(outBodyBuf, outPos, <i32>bCost);
        store<u8>(outBodyBuf + <usize>outPos, OP_CALL);
        outPos++;
        outPos = writeLebU32(outBodyBuf, outPos, gasTargetIdx);
      } else {
        // Inline global counter check:
        // global.get $g; i64.const bCost; i64.lt_u; if void; unreachable; end;
        // global.get $g; i64.const bCost; i64.sub; global.set $g;
        store<u8>(outBodyBuf + <usize>outPos, OP_GLOBAL_GET);
        outPos++;
        outPos = writeLebU32(outBodyBuf, outPos, gasTargetIdx);
        store<u8>(outBodyBuf + <usize>outPos, OP_I64_CONST);
        outPos++;
        outPos = writeLebS64(outBodyBuf, outPos, <i64>bCost);
        store<u8>(outBodyBuf + <usize>outPos, OP_I64_LT_U);
        outPos++;
        store<u8>(outBodyBuf + <usize>outPos, OP_IF);
        outPos++;
        store<u8>(outBodyBuf + <usize>outPos, 0x40); // empty blocktype
        outPos++;
        store<u8>(outBodyBuf + <usize>outPos, OP_UNREACHABLE);
        outPos++;
        store<u8>(outBodyBuf + <usize>outPos, OP_END);
        outPos++;
        store<u8>(outBodyBuf + <usize>outPos, OP_GLOBAL_GET);
        outPos++;
        outPos = writeLebU32(outBodyBuf, outPos, gasTargetIdx);
        store<u8>(outBodyBuf + <usize>outPos, OP_I64_CONST);
        outPos++;
        outPos = writeLebS64(outBodyBuf, outPos, <i64>bCost);
        store<u8>(outBodyBuf + <usize>outPos, OP_I64_SUB);
        outPos++;
        store<u8>(outBodyBuf + <usize>outPos, OP_GLOBAL_SET);
        outPos++;
        outPos = writeLebU32(outBodyBuf, outPos, gasTargetIdx);
      }
    }

    const firstStart = load<i32>(instrTablePtr + <usize>(firstInstr * 16));
    const lastEnd = load<i32>(instrTablePtr + <usize>((firstInstr + count - 1) * 16 + 4));
    const spanLen = lastEnd - firstStart;
    if (outPos + spanLen > BUF_CAP) return -11;
    copyBytes(outBodyBuf, outPos, inBodyBuf, firstStart, spanLen);
    outPos += spanLen;
  }

  store<u32>(rewriteStatsPtr, <u32>instrCount);
  store<u32>(rewriteStatsPtr + 4, <u32>blockCount);
  store<u32>(rewriteStatsPtr + 8, injectedChecks);
  store<u32>(rewriteStatsPtr + 12, <u32>outPos);
  store<u64>(rewriteStatsPtr + 16, totalStaticCost);
  return outPos;
}

// Lightweight Wasm MVP body interpreter verifying functional equivalence & exact gas accounting
// Executes `bodyPtr[0..bodyLen)` with `arg0`, `arg1` and initial `gasBudget`.
// Status written to `rewriteStatsPtr + 24`: 0 = ok, 1 = out of gas, 2 = trap/error.
// Remaining gas written to `rewriteStatsPtr + 32`.
export function executeWasmBody(
  bodyPtr: usize,
  bodyLen: i32,
  arg0: i32,
  arg1: i32,
  gasBudget: i64,
  gasTargetIdx: u32
): i32 {
  // Parse locals
  let cur: i32 = readLebU32(bodyPtr, 0, bodyLen, tmpScalarPtr);
  if (cur < 0) {
    store<u32>(rewriteStatsPtr + 24, 2);
    return 0;
  }
  const localDeclCount: u32 = load<u32>(tmpScalarPtr);
  for (let i: u32 = 0; i < localDeclCount; i++) {
    cur = readLebU32(bodyPtr, cur, bodyLen, tmpScalarPtr);
    if (cur < 0 || cur >= bodyLen) {
      store<u32>(rewriteStatsPtr + 24, 2);
      return 0;
    }
    cur++;
  }

  // Zero locals & set params
  for (let i: i32 = 0; i < 64; i++) store<i32>(simLocalsPtr + <usize>(i * 4), 0);
  store<i32>(simLocalsPtr, arg0);
  store<i32>(simLocalsPtr + 4, arg1);

  // Decode instruction offsets & precompute control-flow end/else matches
  let nInstr: i32 = 0;
  let csTop: i32 = 0;
  while (cur < bodyLen && nInstr < MAX_INSTRS) {
    const op = load<u8>(bodyPtr + <usize>cur);
    const nxt = skipInstruction(bodyPtr, cur, bodyLen);
    if (nxt < 0) {
      store<u32>(rewriteStatsPtr + 24, 2);
      return 0;
    }
    const p = instrTablePtr + <usize>(nInstr * 16);
    store<i32>(p, cur);
    store<i32>(p + 4, nxt);
    store<u8>(p + 8, op);
    store<i32>(matchPcPtr + <usize>(nInstr * 4), -1);
    store<i32>(elsePcPtr + <usize>(nInstr * 4), -1);

    if (op == OP_BLOCK || op == OP_LOOP || op == OP_IF) {
      store<i32>(ctrlMatchStackPtr + <usize>(csTop * 4), nInstr);
      csTop++;
    } else if (op == OP_ELSE) {
      if (csTop <= 0) {
        store<u32>(rewriteStatsPtr + 24, 2);
        return 0;
      }
      const openPc = load<i32>(ctrlMatchStackPtr + <usize>((csTop - 1) * 4));
      store<i32>(elsePcPtr + <usize>(openPc * 4), nInstr);
    } else if (op == OP_END) {
      if (csTop > 0) {
        csTop--;
        const openPc = load<i32>(ctrlMatchStackPtr + <usize>(csTop * 4));
        store<i32>(matchPcPtr + <usize>(openPc * 4), nInstr);
      }
    }
    nInstr++;
    cur = nxt;
  }

  let sp: i32 = 0;
  let cTop: i32 = 1;
  // Frame 0: function body
  store<u8>(simCtrlPtr, OP_BLOCK);
  store<u8>(simCtrlPtr + 1, 1);
  store<i32>(simCtrlPtr + 4, 0);
  store<i32>(simCtrlPtr + 8, -1);
  store<i32>(simCtrlPtr + 12, nInstr - 1);

  let gasRemaining: i64 = gasBudget;
  let pc: i32 = 0;
  let steps: i32 = 0;

  while (pc < nInstr && steps < 200000) {
    steps++;
    const p = instrTablePtr + <usize>(pc * 16);
    const off = load<i32>(p);
    const op = load<u8>(p + 8);

    if (op == OP_NOP) {
      pc++;
    } else if (op == OP_UNREACHABLE) {
      store<u32>(rewriteStatsPtr + 24, 2);
      store<i64>(rewriteStatsPtr + 32, gasRemaining);
      return 0;
    } else if (op == OP_I32_CONST) {
      readLebS32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      store<i32>(simStackPtr + <usize>(sp * 4), load<i32>(tmpScalarPtr));
      sp++;
      pc++;
    } else if (op == OP_I64_CONST) {
      readLebS64(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      // Store low 32 bits for gas comparison path
      store<i32>(simStackPtr + <usize>(sp * 4), <i32>load<i64>(tmpScalarPtr));
      sp++;
      pc++;
    } else if (op == OP_CALL) {
      readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      const fnIdx = load<u32>(tmpScalarPtr);
      if (fnIdx == gasTargetIdx) {
        sp--;
        const cost = <i64><u32>load<i32>(simStackPtr + <usize>(sp * 4));
        if (gasRemaining < cost) {
          store<u32>(rewriteStatsPtr + 24, 1);
          store<i64>(rewriteStatsPtr + 32, gasRemaining);
          return 0;
        }
        gasRemaining -= cost;
      }
      pc++;
    } else if (op == OP_GLOBAL_GET) {
      readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      store<i32>(simStackPtr + <usize>(sp * 4), <i32>gasRemaining);
      sp++;
      pc++;
    } else if (op == OP_GLOBAL_SET) {
      sp--;
      gasRemaining = <i64><u32>load<i32>(simStackPtr + <usize>(sp * 4));
      pc++;
    } else if (op == OP_I64_LT_U) {
      sp -= 2;
      const a = <u32>load<i32>(simStackPtr + <usize>(sp * 4));
      const b = <u32>load<i32>(simStackPtr + <usize>((sp + 1) * 4));
      store<i32>(simStackPtr + <usize>(sp * 4), a < b ? 1 : 0);
      sp++;
      pc++;
    } else if (op == OP_I64_SUB) {
      sp -= 2;
      const a = load<i32>(simStackPtr + <usize>(sp * 4));
      const b = load<i32>(simStackPtr + <usize>((sp + 1) * 4));
      store<i32>(simStackPtr + <usize>(sp * 4), a - b);
      sp++;
      pc++;
    } else if (op == OP_LOCAL_GET) {
      readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      const lidx = load<u32>(tmpScalarPtr) & 63;
      store<i32>(simStackPtr + <usize>(sp * 4), load<i32>(simLocalsPtr + <usize>(lidx * 4)));
      sp++;
      pc++;
    } else if (op == OP_LOCAL_SET) {
      readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      const lidx = load<u32>(tmpScalarPtr) & 63;
      sp--;
      store<i32>(simLocalsPtr + <usize>(lidx * 4), load<i32>(simStackPtr + <usize>(sp * 4)));
      pc++;
    } else if (op == OP_LOCAL_TEE) {
      readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      const lidx = load<u32>(tmpScalarPtr) & 63;
      store<i32>(simLocalsPtr + <usize>(lidx * 4), load<i32>(simStackPtr + <usize>((sp - 1) * 4)));
      pc++;
    } else if (op == OP_DROP) {
      sp--;
      pc++;
    } else if (op == OP_SELECT) {
      sp -= 3;
      const c = load<i32>(simStackPtr + <usize>((sp + 2) * 4));
      const v1 = load<i32>(simStackPtr + <usize>(sp * 4));
      const v2 = load<i32>(simStackPtr + <usize>((sp + 1) * 4));
      store<i32>(simStackPtr + <usize>(sp * 4), c != 0 ? v1 : v2);
      sp++;
      pc++;
    } else if (op == OP_I32_LOAD) {
      let mo = readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      readLebU32(bodyPtr, mo, bodyLen, tmpScalarPtr);
      const memOff = load<u32>(tmpScalarPtr);
      sp--;
      const addr = (<u32>load<i32>(simStackPtr + <usize>(sp * 4)) + memOff) & 4092;
      store<i32>(simStackPtr + <usize>(sp * 4), load<i32>(simMemPtr + <usize>addr));
      sp++;
      pc++;
    } else if (op == OP_I32_STORE) {
      let mo = readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      readLebU32(bodyPtr, mo, bodyLen, tmpScalarPtr);
      const memOff = load<u32>(tmpScalarPtr);
      sp -= 2;
      const addr = (<u32>load<i32>(simStackPtr + <usize>(sp * 4)) + memOff) & 4092;
      const val = load<i32>(simStackPtr + <usize>((sp + 1) * 4));
      store<i32>(simMemPtr + <usize>addr, val);
      pc++;
    } else if (op == OP_BLOCK || op == OP_LOOP) {
      const endPc = load<i32>(matchPcPtr + <usize>(pc * 4));
      const fp = simCtrlPtr + <usize>(cTop * 16);
      store<u8>(fp, op);
      store<i32>(fp + 4, pc);
      store<i32>(fp + 8, -1);
      store<i32>(fp + 12, endPc);
      cTop++;
      pc++;
    } else if (op == OP_IF) {
      sp--;
      const cond = load<i32>(simStackPtr + <usize>(sp * 4));
      const endPc = load<i32>(matchPcPtr + <usize>(pc * 4));
      const ePc = load<i32>(elsePcPtr + <usize>(pc * 4));
      if (cond != 0) {
        const fp = simCtrlPtr + <usize>(cTop * 16);
        store<u8>(fp, OP_IF);
        store<i32>(fp + 4, pc);
        store<i32>(fp + 8, ePc);
        store<i32>(fp + 12, endPc);
        cTop++;
        pc++;
      } else if (ePc >= 0) {
        const fp = simCtrlPtr + <usize>(cTop * 16);
        store<u8>(fp, OP_IF);
        store<i32>(fp + 4, pc);
        store<i32>(fp + 8, ePc);
        store<i32>(fp + 12, endPc);
        cTop++;
        pc = ePc + 1;
      } else {
        pc = endPc + 1;
      }
    } else if (op == OP_ELSE) {
      cTop--;
      const fp = simCtrlPtr + <usize>(cTop * 16);
      pc = load<i32>(fp + 12) + 1;
    } else if (op == OP_END) {
      cTop--;
      if (cTop == 0) break;
      pc++;
    } else if (op == OP_BR || op == OP_BR_IF) {
      readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      const depth = <i32>load<u32>(tmpScalarPtr);
      let take = true;
      if (op == OP_BR_IF) {
        sp--;
        take = load<i32>(simStackPtr + <usize>(sp * 4)) != 0;
      }
      if (!take) {
        pc++;
      } else {
        const targetIdx = cTop - 1 - depth;
        const fp = simCtrlPtr + <usize>(targetIdx * 16);
        const kind = load<u8>(fp);
        if (kind == OP_LOOP) {
          cTop = targetIdx + 1;
          pc = load<i32>(fp + 4) + 1;
        } else {
          cTop = targetIdx;
          if (cTop == 0) break;
          pc = load<i32>(fp + 12) + 1;
        }
      }
    } else if (op == OP_BR_TABLE) {
      let bo = readLebU32(bodyPtr, off + 1, bodyLen, tmpScalarPtr);
      const count = <i32>load<u32>(tmpScalarPtr);
      sp--;
      const idx = <u32>load<i32>(simStackPtr + <usize>(sp * 4));
      let chosenDepth: i32 = 0;
      for (let i: i32 = 0; i <= count; i++) {
        bo = readLebU32(bodyPtr, bo, bodyLen, tmpScalarPtr);
        if (i == <i32>idx || (i == count && idx >= <u32>count)) {
          chosenDepth = <i32>load<u32>(tmpScalarPtr);
        }
      }
      const targetIdx = cTop - 1 - chosenDepth;
      const fp = simCtrlPtr + <usize>(targetIdx * 16);
      const kind = load<u8>(fp);
      if (kind == OP_LOOP) {
        cTop = targetIdx + 1;
        pc = load<i32>(fp + 4) + 1;
      } else {
        cTop = targetIdx;
        if (cTop == 0) break;
        pc = load<i32>(fp + 12) + 1;
      }
    } else if (op == OP_RETURN) {
      break;
    } else if (op == OP_I32_EQZ) {
      const a = load<i32>(simStackPtr + <usize>((sp - 1) * 4));
      store<i32>(simStackPtr + <usize>((sp - 1) * 4), a == 0 ? 1 : 0);
      pc++;
    } else if (op >= OP_I32_EQ && op <= OP_I32_GE_U) {
      sp -= 2;
      const a = load<i32>(simStackPtr + <usize>(sp * 4));
      const b = load<i32>(simStackPtr + <usize>((sp + 1) * 4));
      let res: i32 = 0;
      if (op == OP_I32_EQ) res = a == b ? 1 : 0;
      else if (op == OP_I32_NE) res = a != b ? 1 : 0;
      else if (op == OP_I32_LT_S) res = a < b ? 1 : 0;
      else if (op == OP_I32_LT_U) res = <u32>a < <u32>b ? 1 : 0;
      else if (op == OP_I32_GT_S) res = a > b ? 1 : 0;
      else if (op == OP_I32_GT_U) res = <u32>a > <u32>b ? 1 : 0;
      else if (op == OP_I32_LE_S) res = a <= b ? 1 : 0;
      else if (op == OP_I32_LE_U) res = <u32>a <= <u32>b ? 1 : 0;
      else if (op == OP_I32_GE_S) res = a >= b ? 1 : 0;
      else res = <u32>a >= <u32>b ? 1 : 0;
      store<i32>(simStackPtr + <usize>(sp * 4), res);
      sp++;
      pc++;
    } else if (op >= OP_I32_ADD && op <= OP_I32_ROTR) {
      sp -= 2;
      const a = load<i32>(simStackPtr + <usize>(sp * 4));
      const b = load<i32>(simStackPtr + <usize>((sp + 1) * 4));
      let res: i32 = 0;
      if (op == OP_I32_ADD) res = a + b;
      else if (op == OP_I32_SUB) res = a - b;
      else if (op == OP_I32_MUL) res = a * b;
      else if (op == OP_I32_DIV_S) res = b == 0 ? 0 : a / b;
      else if (op == OP_I32_DIV_U) res = b == 0 ? 0 : <i32>(<u32>a / <u32>b);
      else if (op == OP_I32_REM_S) res = b == 0 ? 0 : a % b;
      else if (op == OP_I32_REM_U) res = b == 0 ? 0 : <i32>(<u32>a % <u32>b);
      else if (op == OP_I32_AND) res = a & b;
      else if (op == OP_I32_OR) res = a | b;
      else if (op == OP_I32_XOR) res = a ^ b;
      else if (op == OP_I32_SHL) res = a << (b & 31);
      else if (op == OP_I32_SHR_S) res = a >> (b & 31);
      else if (op == OP_I32_SHR_U) res = <i32>(<u32>a >>> (b & 31));
      else if (op == OP_I32_ROTL) res = <i32>rotl<u32>(<u32>a, <u32>b);
      else res = <i32>rotr<u32>(<u32>a, <u32>b);
      store<i32>(simStackPtr + <usize>(sp * 4), res);
      sp++;
      pc++;
    } else {
      pc++;
    }
  }

  store<u32>(rewriteStatsPtr + 24, 0);
  store<i64>(rewriteStatsPtr + 32, gasRemaining);
  return sp > 0 ? load<i32>(simStackPtr + <usize>((sp - 1) * 4)) : 0;
}
