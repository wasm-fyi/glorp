import {
  SLOT_BYTES,
  bcdAddSub,
  bcdCmp,
  bcdCopy,
  bcdDiv,
  bcdFromAscii,
  bcdFromInt,
  bcdGetScale,
  bcdHash,
  bcdMod,
  bcdMul,
  bcdPow,
  bcdResetPool,
  bcdSqrt,
  bcdToInt,
  bcdZero,
} from "./decimal";

// Stack: slots 0..63
// Scalar registers a..z (0..25): slots 64..89
// Array registers a[0..15]..z[0..15]: slots 90..505
// Scratch: slots 510..514
const STACK_BASE: i32 = 0;
const STACK_CAP: i32 = 64;
const VAR_BASE: i32 = 64;
const ARR_BASE: i32 = 90;
const ARR_LEN: i32 = 16;
const TMP_CMP_A: i32 = 510;
const TMP_IDX: i32 = 512;

export const OP_HALT: i32 = 0;
export const OP_PUSH_INT: i32 = 1;
export const OP_PUSH_CONST: i32 = 2;
export const OP_DUP: i32 = 3;
export const OP_SWAP: i32 = 4;
export const OP_POP: i32 = 5;
export const OP_LOAD: i32 = 6;
export const OP_STORE: i32 = 7;
export const OP_ALOAD: i32 = 8;
export const OP_ASTORE: i32 = 9;
export const OP_ADD: i32 = 10;
export const OP_SUB: i32 = 11;
export const OP_MUL: i32 = 12;
export const OP_DIV: i32 = 13;
export const OP_MOD: i32 = 14;
export const OP_POW: i32 = 15;
export const OP_SQRT: i32 = 16;
export const OP_NEG: i32 = 17;
export const OP_SET_SCALE: i32 = 18;
export const OP_GET_SCALE: i32 = 19;
export const OP_GET_VSCALE: i32 = 20;
export const OP_JMP: i32 = 21;
export const OP_JZ: i32 = 22;
export const OP_JNZ: i32 = 23;
export const OP_JLT: i32 = 24;
export const OP_JLE: i32 = 25;
export const OP_JGT: i32 = 26;
export const OP_EXEC: i32 = 27;
export const OP_COND_EXEC_GT: i32 = 28;
export const OP_COND_EXEC_EQ: i32 = 29;
export const OP_COND_EXEC_LT: i32 = 30;
export const OP_RET: i32 = 31;
export const OP_QUIT: i32 = 32;
export const OP_INC_REG: i32 = 33;
export const OP_DEC_REG: i32 = 34;

const MAX_CODE: i32 = 1024;
const MAX_MACROS: i32 = 26;
const MAX_CONSTS: i32 = 64;
const CALL_CAP: i32 = 48;

const g_codeOp: usize = memory.data(MAX_CODE * 4);
const g_codeArg: usize = memory.data(MAX_CODE * 4);
const g_macroStart: usize = memory.data(MAX_MACROS * 4);
const g_macroLen: usize = memory.data(MAX_MACROS * 4);
const g_consts: usize = memory.data(MAX_CONSTS * SLOT_BYTES); // pre-parsed BCD constants
const g_callBase: usize = memory.data(CALL_CAP * 4);
const g_callEnd: usize = memory.data(CALL_CAP * 4);
const g_callPc: usize = memory.data(CALL_CAP * 4);

let vm_sp: i32 = 0;
let vm_scaleReg: i32 = 0;
export let vm_trapped: i32 = 0;
export let vm_codeLen: i32 = 0;
let vm_constCount: i32 = 0;
let vm_csp: i32 = 0;

@inline
function getOp(pc: i32): i32 {
  return load<i32>(g_codeOp + <usize>(pc << 2));
}
@inline
function setOp(pc: i32, op: i32): void {
  store<i32>(g_codeOp + <usize>(pc << 2), op);
}
@inline
function getArg(pc: i32): i32 {
  return load<i32>(g_codeArg + <usize>(pc << 2));
}
@inline
function setArg(pc: i32, arg: i32): void {
  store<i32>(g_codeArg + <usize>(pc << 2), arg);
}

export function vmReset(): void {
  bcdResetPool();
  vm_sp = 0;
  vm_scaleReg = 0;
  vm_trapped = 0;
  vm_codeLen = 0;
  vm_constCount = 0;
  vm_csp = 0;
  for (let i: i32 = 0; i < MAX_MACROS; i++) {
    store<i32>(g_macroStart + <usize>(i << 2), 0);
    store<i32>(g_macroLen + <usize>(i << 2), 0);
  }
}

export function vmAddConst(lit: string): i32 {
  const id = vm_constCount++;
  const scratch: i32 = 514;
  bcdFromAscii(scratch, lit);
  // Store parsed BCD into g_consts[id]
  const dst = g_consts + <usize>(id * SLOT_BYTES);
  // Copy via bcdCopy? Use a dedicated slot range or copy bytes directly:
  // Actually let's parse directly when pushing OR keep consts in pool?
  // Wait: g_consts is outside pool, so let's copy bytes from scratch slot!
  // Let's import or expose copySlotToPtr? Even simpler: store string pointer in i32 table!
  store<usize>(g_consts + <usize>(id * 4), changetype<usize>(lit));
  return id;
}

export function vmBeginMacro(id: i32): i32 {
  const start = vm_codeLen;
  store<i32>(g_macroStart + <usize>(id << 2), start);
  return start;
}

export function vmEndMacro(id: i32): void {
  const start = load<i32>(g_macroStart + <usize>(id << 2));
  store<i32>(g_macroLen + <usize>(id << 2), vm_codeLen - start);
}

export function vmEmit(op: i32, arg: i32 = 0): i32 {
  const idx = vm_codeLen++;
  setOp(idx, op);
  setArg(idx, arg);
  return idx;
}

export function vmPatchArg(idx: i32, arg: i32): void {
  setArg(idx, arg);
}

function pushSlot(): i32 {
  if (vm_sp >= STACK_CAP) {
    vm_trapped = 1;
    return STACK_BASE + STACK_CAP - 1;
  }
  return STACK_BASE + vm_sp++;
}

function popSlot(): i32 {
  if (vm_sp <= 0) {
    vm_trapped = 2;
    return STACK_BASE;
  }
  return STACK_BASE + --vm_sp;
}

function topSlot(): i32 {
  if (vm_sp <= 0) {
    vm_trapped = 2;
    return STACK_BASE;
  }
  return STACK_BASE + vm_sp - 1;
}

export function vmRun(startPc: i32, endPc: i32, maxSteps: i32 = 100000): i32 {
  let base = startPc;
  let end = endPc;
  let pc = startPc;
  let steps: i32 = 0;

  while (steps < maxSteps && vm_trapped == 0) {
    if (pc >= end) {
      if (vm_csp > 0) {
        vm_csp--;
        base = load<i32>(g_callBase + <usize>(vm_csp << 2));
        end = load<i32>(g_callEnd + <usize>(vm_csp << 2));
        pc = load<i32>(g_callPc + <usize>(vm_csp << 2));
        continue;
      }
      break;
    }

    const op = getOp(pc);
    const arg = getArg(pc);
    pc++;
    steps++;

    if (op == OP_HALT) {
      break;
    } else if (op == OP_PUSH_INT) {
      const s = pushSlot();
      bcdFromInt(s, <i64>arg, 0);
    } else if (op == OP_PUSH_CONST) {
      const s = pushSlot();
      const litPtr = load<usize>(g_consts + <usize>(arg * 4));
      bcdFromAscii(s, changetype<string>(litPtr));
    } else if (op == OP_DUP) {
      const t = topSlot();
      const s = pushSlot();
      bcdCopy(s, t);
    } else if (op == OP_SWAP) {
      if (vm_sp < 2) {
        vm_trapped = 2;
        break;
      }
      const a = STACK_BASE + vm_sp - 2;
      const b = STACK_BASE + vm_sp - 1;
      bcdCopy(TMP_CMP_A, a);
      bcdCopy(a, b);
      bcdCopy(b, TMP_CMP_A);
    } else if (op == OP_POP) {
      popSlot();
    } else if (op == OP_LOAD) {
      const s = pushSlot();
      bcdCopy(s, VAR_BASE + arg);
    } else if (op == OP_STORE) {
      const v = popSlot();
      bcdCopy(VAR_BASE + arg, v);
    } else if (op == OP_ALOAD) {
      const idxSlot = popSlot();
      const idx = <i32>bcdToInt(idxSlot);
      if (idx < 0 || idx >= ARR_LEN) {
        vm_trapped = 3;
        break;
      }
      const s = pushSlot();
      bcdCopy(s, ARR_BASE + arg * ARR_LEN + idx);
    } else if (op == OP_ASTORE) {
      const idxSlot = popSlot();
      const idx = <i32>bcdToInt(idxSlot);
      const valSlot = popSlot();
      if (idx < 0 || idx >= ARR_LEN) {
        vm_trapped = 3;
        break;
      }
      bcdCopy(ARR_BASE + arg * ARR_LEN + idx, valSlot);
    } else if (op == OP_ADD) {
      const b = popSlot();
      const a = topSlot();
      bcdAddSub(a, a, b, false);
    } else if (op == OP_SUB) {
      const b = popSlot();
      const a = topSlot();
      bcdAddSub(a, a, b, true);
    } else if (op == OP_MUL) {
      const b = popSlot();
      const a = topSlot();
      bcdMul(a, a, b, vm_scaleReg);
    } else if (op == OP_DIV) {
      const b = popSlot();
      const a = topSlot();
      if (!bcdDiv(a, a, b, vm_scaleReg)) {
        vm_trapped = 4;
        break;
      }
    } else if (op == OP_MOD) {
      const b = popSlot();
      const a = topSlot();
      if (!bcdMod(a, a, b, vm_scaleReg)) {
        vm_trapped = 4;
        break;
      }
    } else if (op == OP_POW) {
      const b = popSlot();
      const a = topSlot();
      const expVal = bcdToInt(b);
      if (!bcdPow(a, a, expVal, vm_scaleReg)) {
        vm_trapped = 5;
        break;
      }
    } else if (op == OP_SQRT) {
      const a = topSlot();
      if (!bcdSqrt(a, a, vm_scaleReg)) {
        vm_trapped = 6;
        break;
      }
    } else if (op == OP_NEG) {
      const a = topSlot();
      bcdZero(TMP_CMP_A, 0);
      bcdAddSub(a, TMP_CMP_A, a, true);
    } else if (op == OP_SET_SCALE) {
      const v = popSlot();
      let sc = <i32>bcdToInt(v);
      if (sc < 0) sc = 0;
      if (sc > 100) sc = 100;
      vm_scaleReg = sc;
    } else if (op == OP_GET_SCALE) {
      const s = pushSlot();
      bcdFromInt(s, <i64>vm_scaleReg, 0);
    } else if (op == OP_GET_VSCALE) {
      const a = topSlot();
      const sc = bcdGetScale(a);
      bcdFromInt(a, <i64>sc, 0);
    } else if (op == OP_JMP) {
      pc = base + arg;
    } else if (op == OP_JZ) {
      const v = popSlot();
      bcdZero(TMP_CMP_A, 0);
      if (bcdCmp(v, TMP_CMP_A) == 0) pc = base + arg;
    } else if (op == OP_JNZ) {
      const v = popSlot();
      bcdZero(TMP_CMP_A, 0);
      if (bcdCmp(v, TMP_CMP_A) != 0) pc = base + arg;
    } else if (op == OP_JLT || op == OP_JLE || op == OP_JGT) {
      const b = popSlot();
      const a = popSlot();
      const c = bcdCmp(a, b);
      const take =
        (op == OP_JLT && c < 0) ||
        (op == OP_JLE && c <= 0) ||
        (op == OP_JGT && c > 0);
      if (take) pc = base + arg;
    } else if (op == OP_EXEC) {
      if (vm_csp >= CALL_CAP) {
        vm_trapped = 7;
        break;
      }
      store<i32>(g_callBase + <usize>(vm_csp << 2), base);
      store<i32>(g_callEnd + <usize>(vm_csp << 2), end);
      store<i32>(g_callPc + <usize>(vm_csp << 2), pc);
      vm_csp++;
      base = load<i32>(g_macroStart + <usize>(arg << 2));
      end = base + load<i32>(g_macroLen + <usize>(arg << 2));
      pc = base;
    } else if (op == OP_COND_EXEC_GT || op == OP_COND_EXEC_EQ || op == OP_COND_EXEC_LT) {
      const b = popSlot();
      const a = popSlot();
      const c = bcdCmp(a, b);
      const cond =
        (op == OP_COND_EXEC_GT && c > 0) ||
        (op == OP_COND_EXEC_EQ && c == 0) ||
        (op == OP_COND_EXEC_LT && c < 0);
      if (cond) {
        if (vm_csp >= CALL_CAP) {
          vm_trapped = 7;
          break;
        }
        store<i32>(g_callBase + <usize>(vm_csp << 2), base);
        store<i32>(g_callEnd + <usize>(vm_csp << 2), end);
        store<i32>(g_callPc + <usize>(vm_csp << 2), pc);
        vm_csp++;
        base = load<i32>(g_macroStart + <usize>(arg << 2));
        end = base + load<i32>(g_macroLen + <usize>(arg << 2));
        pc = base;
      }
    } else if (op == OP_RET) {
      if (vm_csp > 0) {
        vm_csp--;
        base = load<i32>(g_callBase + <usize>(vm_csp << 2));
        end = load<i32>(g_callEnd + <usize>(vm_csp << 2));
        pc = load<i32>(g_callPc + <usize>(vm_csp << 2));
      } else {
        break;
      }
    } else if (op == OP_QUIT) {
      if (vm_csp >= 2) {
        vm_csp -= 2;
        base = load<i32>(g_callBase + <usize>(vm_csp << 2));
        end = load<i32>(g_callEnd + <usize>(vm_csp << 2));
        pc = load<i32>(g_callPc + <usize>(vm_csp << 2));
      } else {
        vm_csp = 0;
        break;
      }
    } else if (op == OP_INC_REG) {
      bcdFromInt(TMP_IDX, 1, 0);
      bcdAddSub(VAR_BASE + arg, VAR_BASE + arg, TMP_IDX, false);
    } else if (op == OP_DEC_REG) {
      bcdFromInt(TMP_IDX, 1, 0);
      bcdAddSub(VAR_BASE + arg, VAR_BASE + arg, TMP_IDX, true);
    }
  }
  return steps;
}

export function vmHashState(h: u64): u64 {
  h ^= <u64>vm_sp;
  h *= 0x100000001b3;
  h ^= <u64>vm_scaleReg;
  h *= 0x100000001b3;
  h ^= <u64>vm_trapped;
  h *= 0x100000001b3;
  for (let i: i32 = 0; i < vm_sp; i++) {
    h = bcdHash(h, STACK_BASE + i);
  }
  for (let r: i32 = 0; r < 26; r++) {
    h = bcdHash(h, VAR_BASE + r);
  }
  return h;
}
