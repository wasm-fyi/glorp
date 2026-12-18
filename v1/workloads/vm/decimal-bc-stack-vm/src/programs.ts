import { bcdCmp, bcdFromAscii, bcdGetScale, bcdHash } from "./decimal";
import {
  OP_ADD,
  OP_ALOAD,
  OP_ASTORE,
  OP_COND_EXEC_GT,
  OP_DEC_REG,
  OP_DIV,
  OP_DUP,
  OP_EXEC,
  OP_GET_VSCALE,
  OP_HALT,
  OP_INC_REG,
  OP_JGT,
  OP_JLE,
  OP_JMP,
  OP_LOAD,
  OP_MOD,
  OP_MUL,
  OP_NEG,
  OP_POW,
  OP_PUSH_CONST,
  OP_PUSH_INT,
  OP_RET,
  OP_SET_SCALE,
  OP_SQRT,
  OP_STORE,
  OP_SUB,
  OP_SWAP,
  vmAddConst,
  vmBeginMacro,
  vmEmit,
  vmEndMacro,
  vmHashState,
  vmPatchArg,
  vmReset,
  vmRun,
  vm_codeLen,
  vm_trapped,
} from "./vm";

const REF_SLOT: i32 = 515;

function verifyGolden(): u64 {
  vmReset();
  const h: u64 = 0xcbf29ce484222325;

  const c123 = vmAddConst("1.23");
  const c4567 = vmAddConst("4.567");
  const c105 = vmAddConst("10.5");
  const c32 = vmAddConst("3.2");

  const start = vm_codeLen;
  // 1) scale=0: 1.23 * 4.567 -> 5.617 (scale=3)
  vmEmit(OP_PUSH_INT, 0);
  vmEmit(OP_SET_SCALE);
  vmEmit(OP_PUSH_CONST, c123);
  vmEmit(OP_PUSH_CONST, c4567);
  vmEmit(OP_MUL);
  vmEmit(OP_STORE, 0);

  // 2) scale=10: 1.23 * 4.567 -> 5.61741 (scale=5)
  vmEmit(OP_PUSH_INT, 10);
  vmEmit(OP_SET_SCALE);
  vmEmit(OP_PUSH_CONST, c123);
  vmEmit(OP_PUSH_CONST, c4567);
  vmEmit(OP_MUL);
  vmEmit(OP_STORE, 1);

  // 3) scale=50: sqrt(2)
  vmEmit(OP_PUSH_INT, 50);
  vmEmit(OP_SET_SCALE);
  vmEmit(OP_PUSH_INT, 2);
  vmEmit(OP_SQRT);
  vmEmit(OP_STORE, 2);

  // 4) scale=12: 2 ^ -10
  vmEmit(OP_PUSH_INT, 12);
  vmEmit(OP_SET_SCALE);
  vmEmit(OP_PUSH_INT, 2);
  vmEmit(OP_PUSH_INT, -10);
  vmEmit(OP_POW);
  vmEmit(OP_STORE, 3);

  // 5) scale=2: 10.5 % 3.2 -> 0.004
  vmEmit(OP_PUSH_INT, 2);
  vmEmit(OP_SET_SCALE);
  vmEmit(OP_PUSH_CONST, c105);
  vmEmit(OP_PUSH_CONST, c32);
  vmEmit(OP_MOD);
  vmEmit(OP_STORE, 4);

  vmEmit(OP_HALT);
  vmRun(start, vm_codeLen);
  if (vm_trapped != 0) return 0;

  bcdFromAscii(REF_SLOT, "5.617");
  if (bcdCmp(64, REF_SLOT) != 0 || bcdGetScale(64) != 3) return 0;

  bcdFromAscii(REF_SLOT, "5.61741");
  if (bcdCmp(65, REF_SLOT) != 0 || bcdGetScale(65) != 5) return 0;

  bcdFromAscii(REF_SLOT, "1.41421356237309504880168872420969807856967187537694");
  if (bcdCmp(66, REF_SLOT) != 0 || bcdGetScale(66) != 50) return 0;

  bcdFromAscii(REF_SLOT, "0.000976562500");
  if (bcdCmp(67, REF_SLOT) != 0 || bcdGetScale(67) != 12) return 0;

  bcdFromAscii(REF_SLOT, "0.004");
  if (bcdCmp(68, REF_SLOT) != 0 || bcdGetScale(68) != 3) return 0;

  return vmHashState(h);
}

function runDcFactorial(n: i32): u64 {
  vmReset();
  const mStart = vmBeginMacro(5);
  vmEmit(OP_DUP);
  vmEmit(OP_PUSH_INT, 1);
  const jDone = vmEmit(OP_JLE, 0);
  vmEmit(OP_DUP);
  vmEmit(OP_PUSH_INT, 1);
  vmEmit(OP_SUB);
  vmEmit(OP_EXEC, 5);
  vmEmit(OP_MUL);
  vmPatchArg(jDone, vm_codeLen - mStart);
  vmEmit(OP_RET);
  vmEndMacro(5);

  const mainStart = vm_codeLen;
  vmEmit(OP_PUSH_INT, 0);
  vmEmit(OP_SET_SCALE);
  vmEmit(OP_PUSH_INT, n);
  vmEmit(OP_EXEC, 5);
  vmEmit(OP_STORE, 0);
  vmEmit(OP_HALT);

  vmRun(mainStart, vm_codeLen);
  if (vm_trapped != 0) return 0;

  if (n == 40) {
    bcdFromAscii(REF_SLOT, "815915283247897734345611269596115894272000000000");
    if (bcdCmp(64, REF_SLOT) != 0) return 0;
  }
  return vmHashState(0x9e3779b97f4a7c15);
}

function runMachinPi(scale: i32, terms: i32): u64 {
  vmReset();
  const mAtan = vmBeginMacro(0);
  vmEmit(OP_PUSH_INT, 1);
  vmEmit(OP_LOAD, 0);
  vmEmit(OP_DIV);
  vmEmit(OP_STORE, 2);
  vmEmit(OP_LOAD, 2);
  vmEmit(OP_STORE, 1);
  vmEmit(OP_LOAD, 0);
  vmEmit(OP_DUP);
  vmEmit(OP_MUL);
  vmEmit(OP_STORE, 3);
  vmEmit(OP_PUSH_INT, 1);
  vmEmit(OP_STORE, 4);
  vmEmit(OP_PUSH_INT, 1);
  vmEmit(OP_STORE, 5);
  vmEmit(OP_PUSH_INT, 0);
  vmEmit(OP_STORE, 6);

  const loopHead = vm_codeLen - mAtan;
  vmEmit(OP_INC_REG, 6);
  vmEmit(OP_LOAD, 6);
  vmEmit(OP_LOAD, 7);
  const jEnd = vmEmit(OP_JGT, 0);

  vmEmit(OP_LOAD, 2);
  vmEmit(OP_LOAD, 3);
  vmEmit(OP_DIV);
  vmEmit(OP_STORE, 2);

  vmEmit(OP_LOAD, 4);
  vmEmit(OP_PUSH_INT, 2);
  vmEmit(OP_ADD);
  vmEmit(OP_STORE, 4);

  vmEmit(OP_LOAD, 5);
  vmEmit(OP_NEG);
  vmEmit(OP_STORE, 5);

  vmEmit(OP_LOAD, 2);
  vmEmit(OP_LOAD, 4);
  vmEmit(OP_DIV);
  vmEmit(OP_LOAD, 5);
  vmEmit(OP_MUL);
  vmEmit(OP_DUP);
  vmEmit(OP_LOAD, 6);
  vmEmit(OP_PUSH_INT, 16);
  vmEmit(OP_MOD);
  vmEmit(OP_ASTORE, 0);
  vmEmit(OP_LOAD, 1);
  vmEmit(OP_ADD);
  vmEmit(OP_STORE, 1);

  vmEmit(OP_JMP, loopHead);
  vmPatchArg(jEnd, vm_codeLen - mAtan);
  vmEmit(OP_RET);
  vmEndMacro(0);

  const mainStart = vm_codeLen;
  vmEmit(OP_PUSH_INT, scale);
  vmEmit(OP_SET_SCALE);

  vmEmit(OP_PUSH_INT, 5);
  vmEmit(OP_STORE, 0);
  vmEmit(OP_PUSH_INT, terms);
  vmEmit(OP_STORE, 7);
  vmEmit(OP_EXEC, 0);
  vmEmit(OP_LOAD, 1);
  vmEmit(OP_PUSH_INT, 16);
  vmEmit(OP_MUL);
  vmEmit(OP_STORE, 8);

  vmEmit(OP_PUSH_INT, 239);
  vmEmit(OP_STORE, 0);
  vmEmit(OP_PUSH_INT, (terms >> 1) + 2);
  vmEmit(OP_STORE, 7);
  vmEmit(OP_EXEC, 0);
  vmEmit(OP_LOAD, 1);
  vmEmit(OP_PUSH_INT, 4);
  vmEmit(OP_MUL);
  vmEmit(OP_STORE, 9);

  vmEmit(OP_LOAD, 8);
  vmEmit(OP_LOAD, 9);
  vmEmit(OP_SUB);
  vmEmit(OP_STORE, 10);

  vmEmit(OP_HALT);
  vmRun(mainStart, vm_codeLen, 200000);
  if (vm_trapped != 0) return 0;

  let h: u64 = 0x517cc1b727220a95;
  h = vmHashState(h);
  for (let i: i32 = 0; i < 16; i++) {
    h = bcdHash(h, 90 + i);
  }
  return h;
}

function runNewtonAndCompound(round: i32): u64 {
  vmReset();
  const cInit = vmAddConst("2.1");
  const cRate = vmAddConst("1.0045");

  const mNewt = vmBeginMacro(1);
  vmEmit(OP_LOAD, 10);
  vmEmit(OP_PUSH_INT, 3);
  vmEmit(OP_POW);
  vmEmit(OP_LOAD, 10);
  vmEmit(OP_PUSH_INT, 2);
  vmEmit(OP_MUL);
  vmEmit(OP_SUB);
  vmEmit(OP_PUSH_INT, 5);
  vmEmit(OP_SUB);
  vmEmit(OP_LOAD, 10);
  vmEmit(OP_PUSH_INT, 2);
  vmEmit(OP_POW);
  vmEmit(OP_PUSH_INT, 3);
  vmEmit(OP_MUL);
  vmEmit(OP_PUSH_INT, 2);
  vmEmit(OP_SUB);
  vmEmit(OP_DIV);
  vmEmit(OP_LOAD, 10);
  vmEmit(OP_SWAP);
  vmEmit(OP_SUB);
  vmEmit(OP_STORE, 10);
  vmEmit(OP_RET);
  vmEndMacro(1);

  const mIter = vmBeginMacro(2);
  vmEmit(OP_EXEC, 1);
  vmEmit(OP_DEC_REG, 11);
  vmEmit(OP_LOAD, 11);
  vmEmit(OP_PUSH_INT, 0);
  vmEmit(OP_COND_EXEC_GT, 2);
  vmEmit(OP_RET);
  vmEndMacro(2);

  const mainStart = vm_codeLen;
  const sc = 24 + (round & 7) * 2;
  vmEmit(OP_PUSH_INT, sc);
  vmEmit(OP_SET_SCALE);

  vmEmit(OP_PUSH_CONST, cInit);
  vmEmit(OP_STORE, 10);
  vmEmit(OP_PUSH_INT, 8);
  vmEmit(OP_STORE, 11);
  vmEmit(OP_EXEC, 2);

  vmEmit(OP_PUSH_INT, 1);
  vmEmit(OP_PUSH_INT, 5 + (round & 3));
  vmEmit(OP_SQRT);
  vmEmit(OP_ADD);
  vmEmit(OP_PUSH_INT, 2);
  vmEmit(OP_DIV);
  vmEmit(OP_STORE, 12);

  vmEmit(OP_PUSH_INT, 1000 + round * 125);
  vmEmit(OP_PUSH_INT, 0);
  vmEmit(OP_ASTORE, 1);
  vmEmit(OP_PUSH_INT, 1);
  vmEmit(OP_STORE, 13);
  const cLoop = vm_codeLen - mainStart;
  vmEmit(OP_LOAD, 13);
  vmEmit(OP_PUSH_INT, 15);
  const cDone = vmEmit(OP_JGT, 0);

  vmEmit(OP_LOAD, 13);
  vmEmit(OP_PUSH_INT, 1);
  vmEmit(OP_SUB);
  vmEmit(OP_ALOAD, 1);
  vmEmit(OP_PUSH_CONST, cRate);
  vmEmit(OP_MUL);
  vmEmit(OP_LOAD, 13);
  vmEmit(OP_ASTORE, 1);

  vmEmit(OP_INC_REG, 13);
  vmEmit(OP_JMP, cLoop);
  vmPatchArg(cDone, vm_codeLen - mainStart);

  vmEmit(OP_LOAD, 10);
  vmEmit(OP_GET_VSCALE);
  vmEmit(OP_STORE, 14);
  vmEmit(OP_HALT);

  vmRun(mainStart, vm_codeLen, 200000);
  if (vm_trapped != 0) return 0;

  let h: u64 = 0x243f6a8885a308d3;
  h = vmHashState(h);
  for (let i: i32 = 0; i < 16; i++) {
    h = bcdHash(h, 90 + 16 + i);
  }
  return h;
}

export function runAllPrograms(): u64 {
  let checksum: u64 = 0xcbf29ce484222325;

  const g = verifyGolden();
  if (g == 0) return 0xDEAD0001;
  checksum ^= g;
  checksum *= 0x100000001b3;

  const f = runDcFactorial(40);
  if (f == 0) return 0xDEAD0002;
  checksum ^= f;
  checksum *= 0x100000001b3;

  const pi = runMachinPi(46, 36);
  if (pi == 0) return 0xDEAD0003;
  checksum ^= pi;
  checksum *= 0x100000001b3;

  for (let r: i32 = 0; r < 6; r++) {
    const nr = runNewtonAndCompound(r);
    if (nr == 0) return 0xDEAD0004 | <u64>r;
    checksum ^= nr;
    checksum *= 0x100000001b3;
  }

  return checksum;
}
