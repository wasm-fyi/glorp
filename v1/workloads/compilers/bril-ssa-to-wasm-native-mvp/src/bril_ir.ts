// Bril SSA IR static arena representation (zero heap leaks, 100% idempotent)

export const MAX_FUNCS: i32 = 4;
export const MAX_BLOCKS: i32 = 32;
export const MAX_INSTRS: i32 = 256;
export const MAX_VARS: i32 = 128;
export const MAX_ARGS: i32 = 4;
export const MAX_LABELS: i32 = 32;

export enum BrilOp {
  Nop = 0,
  Const = 1,
  Add = 2,
  Sub = 3,
  Mul = 4,
  Div = 5,
  Eq = 6,
  Lt = 7,
  Gt = 8,
  Le = 9,
  Ge = 10,
  Not = 11,
  And = 12,
  Or = 13,
  Id = 14,
  Jmp = 15,
  Br = 16,
  Ret = 17,
  Phi = 18,
  Call = 19,
}

// Flat instruction storage (parallel typed arrays in static memory)
export const instrOp = new StaticArray<u8>(MAX_INSTRS);
export const instrDest = new StaticArray<i16>(MAX_INSTRS); // var id or -1
export const instrArgCount = new StaticArray<u8>(MAX_INSTRS);
export const instrArg0 = new StaticArray<i16>(MAX_INSTRS);
export const instrArg1 = new StaticArray<i16>(MAX_INSTRS);
export const instrArg2 = new StaticArray<i16>(MAX_INSTRS);
export const instrArg3 = new StaticArray<i16>(MAX_INSTRS);
export const instrVal = new StaticArray<i64>(MAX_INSTRS);
export const instrLbl0 = new StaticArray<i16>(MAX_INSTRS); // block or func id
export const instrLbl1 = new StaticArray<i16>(MAX_INSTRS);
export const instrBlock = new StaticArray<i16>(MAX_INSTRS);
export const instrDead = new StaticArray<u8>(MAX_INSTRS);

// Phi incoming block IDs (up to 4 incoming edges per phi)
export const phiInBlk0 = new StaticArray<i16>(MAX_INSTRS);
export const phiInBlk1 = new StaticArray<i16>(MAX_INSTRS);
export const phiInBlk2 = new StaticArray<i16>(MAX_INSTRS);
export const phiInBlk3 = new StaticArray<i16>(MAX_INSTRS);

// Basic block metadata
export const blkStart = new StaticArray<i16>(MAX_BLOCKS);
export const blkEnd = new StaticArray<i16>(MAX_BLOCKS); // exclusive
export const blkSucc0 = new StaticArray<i16>(MAX_BLOCKS);
export const blkSucc1 = new StaticArray<i16>(MAX_BLOCKS);
export const blkPredCount = new StaticArray<u8>(MAX_BLOCKS);
export const blkPreds = new StaticArray<i16>(MAX_BLOCKS * 4);
export const blkIdom = new StaticArray<i16>(MAX_BLOCKS);
export const blkDomDepth = new StaticArray<i16>(MAX_BLOCKS);

// Per-function descriptor
export const fnNameHash = new StaticArray<u32>(MAX_FUNCS);
export const fnArgCount = new StaticArray<u8>(MAX_FUNCS);
export const fnArgVars = new StaticArray<i16>(MAX_FUNCS * MAX_ARGS);
export const fnBlkStart = new StaticArray<i16>(MAX_FUNCS);
export const fnBlkCount = new StaticArray<i16>(MAX_FUNCS);
export const fnInstrStart = new StaticArray<i16>(MAX_FUNCS);
export const fnInstrCount = new StaticArray<i16>(MAX_FUNCS);

// Variable name table (FNV-1a hash per variable within current program)
export const varHashes = new StaticArray<u32>(MAX_VARS);
export const labelHashes = new StaticArray<u32>(MAX_LABELS);
export const labelBlock = new StaticArray<i16>(MAX_LABELS);

// Extra per-block Phi list
export const MAX_PHIS: i32 = 64;
export const blkPhiStart = new StaticArray<i16>(MAX_BLOCKS);
export const blkPhiCount = new StaticArray<u8>(MAX_BLOCKS);
export const phiVar = new StaticArray<i16>(MAX_PHIS);
export const phiInstrIdx = new StaticArray<i16>(MAX_PHIS);

// Global counts (reset on each parse)
export let gNumFuncs: i32 = 0;
export let gNumBlocks: i32 = 0;
export let gNumInstrs: i32 = 0;
export let gNumVars: i32 = 0;
export let gNumLabels: i32 = 0;

export function resetIR(): void {
  gNumFuncs = 0;
  gNumBlocks = 0;
  gNumInstrs = 0;
  gNumVars = 0;
  gNumLabels = 0;
  for (let i: i32 = 0; i < MAX_INSTRS; i++) {
    unchecked((instrOp[i] = 0));
    unchecked((instrDest[i] = -1));
    unchecked((instrArgCount[i] = 0));
    unchecked((instrArg0[i] = -1));
    unchecked((instrArg1[i] = -1));
    unchecked((instrArg2[i] = -1));
    unchecked((instrArg3[i] = -1));
    unchecked((instrVal[i] = 0));
    unchecked((instrLbl0[i] = -1));
    unchecked((instrLbl1[i] = -1));
    unchecked((instrBlock[i] = -1));
    unchecked((instrDead[i] = 0));
    unchecked((phiInBlk0[i] = -1));
    unchecked((phiInBlk1[i] = -1));
    unchecked((phiInBlk2[i] = -1));
    unchecked((phiInBlk3[i] = -1));
  }
  for (let b: i32 = 0; b < MAX_BLOCKS; b++) {
    unchecked((blkStart[b] = 0));
    unchecked((blkEnd[b] = 0));
    unchecked((blkSucc0[b] = -1));
    unchecked((blkSucc1[b] = -1));
    unchecked((blkPredCount[b] = 0));
    unchecked((blkIdom[b] = -1));
    unchecked((blkDomDepth[b] = 0));
    unchecked((blkPhiStart[b] = 0));
    unchecked((blkPhiCount[b] = 0));
  }
}

export function setCounts(funcs: i32, blocks: i32, instrs: i32, vars: i32, labels: i32): void {
  gNumFuncs = funcs;
  gNumBlocks = blocks;
  gNumInstrs = instrs;
  gNumVars = vars;
  gNumLabels = labels;
}

export function internVar(hash: u32): i16 {
  for (let i: i32 = 0; i < gNumVars; i++) {
    if (unchecked(varHashes[i]) == hash) return <i16>i;
  }
  if (gNumVars >= MAX_VARS) return 0;
  const id = <i16>gNumVars;
  unchecked((varHashes[gNumVars] = hash));
  gNumVars++;
  return id;
}

export function allocSynthVar(seed: u32): i16 {
  if (gNumVars >= MAX_VARS) return 0;
  const id = <i16>gNumVars;
  unchecked((varHashes[gNumVars] = 0x80000000 ^ (<u32>id * 2654435761) ^ seed));
  gNumVars++;
  return id;
}

export function internLabel(hash: u32): i16 {
  for (let i: i32 = 0; i < gNumLabels; i++) {
    if (unchecked(labelHashes[i]) == hash) return <i16>i;
  }
  if (gNumLabels >= MAX_LABELS) return 0;
  const id = <i16>gNumLabels;
  unchecked((labelHashes[gNumLabels] = hash));
  unchecked((labelBlock[gNumLabels] = -1));
  gNumLabels++;
  return id;
}

export function addInstrRaw(
  op: u8,
  dest: i16,
  argCount: u8,
  a0: i16,
  a1: i16,
  val: i64,
  l0: i16,
  l1: i16,
  blk: i16
): i32 {
  if (gNumInstrs >= MAX_INSTRS) return -1;
  const idx = gNumInstrs;
  unchecked((instrOp[idx] = op));
  unchecked((instrDest[idx] = dest));
  unchecked((instrArgCount[idx] = argCount));
  unchecked((instrArg0[idx] = a0));
  unchecked((instrArg1[idx] = a1));
  unchecked((instrVal[idx] = val));
  unchecked((instrLbl0[idx] = l0));
  unchecked((instrLbl1[idx] = l1));
  unchecked((instrBlock[idx] = blk));
  unchecked((instrDead[idx] = 0));
  gNumInstrs++;
  return idx;
}

export function getInstrArg(idx: i32, k: i32): i16 {
  if (k == 0) return unchecked(instrArg0[idx]);
  if (k == 1) return unchecked(instrArg1[idx]);
  if (k == 2) return unchecked(instrArg2[idx]);
  return unchecked(instrArg3[idx]);
}

export function setInstrArg(idx: i32, k: i32, v: i16): void {
  if (k == 0) unchecked((instrArg0[idx] = v));
  else if (k == 1) unchecked((instrArg1[idx] = v));
  else if (k == 2) unchecked((instrArg2[idx] = v));
  else unchecked((instrArg3[idx] = v));
}

export function getPhiInBlk(idx: i32, k: i32): i16 {
  if (k == 0) return unchecked(phiInBlk0[idx]);
  if (k == 1) return unchecked(phiInBlk1[idx]);
  if (k == 2) return unchecked(phiInBlk2[idx]);
  return unchecked(phiInBlk3[idx]);
}

export function setPhiInBlk(idx: i32, k: i32, b: i16): void {
  if (k == 0) unchecked((phiInBlk0[idx] = b));
  else if (k == 1) unchecked((phiInBlk1[idx] = b));
  else if (k == 2) unchecked((phiInBlk2[idx] = b));
  else unchecked((phiInBlk3[idx] = b));
}

// Concrete Bril interpreter (works on both pre-SSA and post-SSA with Phi nodes)
const interpVars = new StaticArray<i64>(MAX_VARS);
const phiScratchVals = new StaticArray<i64>(MAX_PHIS);
const phiScratchDsts = new StaticArray<i16>(MAX_PHIS);

export function evalBrilFunction(fnIdx: i32, arg0: i64, arg1: i64): i64 {
  for (let i: i32 = 0; i < MAX_VARS; i++) unchecked((interpVars[i] = 0));
  const argc = <i32>unchecked(fnArgCount[fnIdx]);
  if (argc >= 1) unchecked((interpVars[fnArgVars[fnIdx * MAX_ARGS + 0]] = arg0));
  if (argc >= 2) unchecked((interpVars[fnArgVars[fnIdx * MAX_ARGS + 1]] = arg1));

  const bStart = <i32>unchecked(fnBlkStart[fnIdx]);
  let curBlk = bStart;
  let prevBlk: i32 = -1;
  let steps: i32 = 0;

  while (curBlk >= bStart && steps < 4096) {
    steps++;
    const iStart = <i32>unchecked(blkStart[curBlk]);
    const iEnd = <i32>unchecked(blkEnd[curBlk]);

    // First evaluate all Phi nodes simultaneously using prevBlk
    const phiS = <i32>unchecked(blkPhiStart[curBlk]);
    const phiC = <i32>unchecked(blkPhiCount[curBlk]);
    let pWrites: i32 = 0;
    for (let p: i32 = 0; p < phiC; p++) {
      const pi = <i32>unchecked(phiInstrIdx[phiS + p]);
      if (unchecked(instrDead[pi]) != 0) continue;
      const cnt = <i32>unchecked(instrArgCount[pi]);
      const dst = <i16>unchecked(instrDest[pi]);
      for (let k: i32 = 0; k < cnt; k++) {
        if (<i32>getPhiInBlk(pi, k) == prevBlk) {
          const av = <i32>getInstrArg(pi, k);
          if (av >= 0 && dst >= 0 && pWrites < MAX_PHIS) {
            unchecked((phiScratchDsts[pWrites] = dst));
            unchecked((phiScratchVals[pWrites] = interpVars[av]));
            pWrites++;
          }
          break;
        }
      }
    }
    for (let w: i32 = 0; w < pWrites; w++) {
      unchecked((interpVars[<i32>phiScratchDsts[w]] = phiScratchVals[w]));
    }
    for (let i: i32 = iStart; i < iEnd; i++) {
      if (unchecked(instrDead[i]) != 0) continue;
      if (unchecked(instrOp[i]) != <u8>BrilOp.Phi) continue;
      const cnt = <i32>unchecked(instrArgCount[i]);
      const dst = <i32>unchecked(instrDest[i]);
      for (let k: i32 = 0; k < cnt; k++) {
        if (<i32>getPhiInBlk(i, k) == prevBlk) {
          const av = <i32>getInstrArg(i, k);
          if (av >= 0 && dst >= 0) {
            unchecked((interpVars[dst] = interpVars[av]));
          }
          break;
        }
      }
    }

    let jumped = false;
    let nextBlk = <i32>unchecked(blkSucc0[curBlk]);

    for (let i: i32 = iStart; i < iEnd; i++) {
      if (unchecked(instrDead[i]) != 0) continue;
      const op = <BrilOp>unchecked(instrOp[i]);
      if (op == BrilOp.Phi || op == BrilOp.Nop) continue;

      const dst = <i32>unchecked(instrDest[i]);
      const a0 = <i32>unchecked(instrArg0[i]);
      const a1 = <i32>unchecked(instrArg1[i]);
      const v0: i64 = a0 >= 0 ? unchecked(interpVars[a0]) : 0;
      const v1: i64 = a1 >= 0 ? unchecked(interpVars[a1]) : 0;

      if (op == BrilOp.Const) {
        if (dst >= 0) unchecked((interpVars[dst] = instrVal[i]));
      } else if (op == BrilOp.Add) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 + v1));
      } else if (op == BrilOp.Sub) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 - v1));
      } else if (op == BrilOp.Mul) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 * v1));
      } else if (op == BrilOp.Div) {
        if (dst >= 0) unchecked((interpVars[dst] = v1 != 0 ? v0 / v1 : 0));
      } else if (op == BrilOp.Eq) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 == v1 ? 1 : 0));
      } else if (op == BrilOp.Lt) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 < v1 ? 1 : 0));
      } else if (op == BrilOp.Gt) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 > v1 ? 1 : 0));
      } else if (op == BrilOp.Le) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 <= v1 ? 1 : 0));
      } else if (op == BrilOp.Ge) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 >= v1 ? 1 : 0));
      } else if (op == BrilOp.Not) {
        if (dst >= 0) unchecked((interpVars[dst] = v0 == 0 ? 1 : 0));
      } else if (op == BrilOp.And) {
        if (dst >= 0) unchecked((interpVars[dst] = (v0 != 0 && v1 != 0) ? 1 : 0));
      } else if (op == BrilOp.Or) {
        if (dst >= 0) unchecked((interpVars[dst] = (v0 != 0 || v1 != 0) ? 1 : 0));
      } else if (op == BrilOp.Id) {
        if (dst >= 0) unchecked((interpVars[dst] = v0));
      } else if (op == BrilOp.Jmp) {
        nextBlk = <i32>unchecked(instrLbl0[i]);
        jumped = true;
        break;
      } else if (op == BrilOp.Br) {
        nextBlk = v0 != 0 ? <i32>unchecked(instrLbl0[i]) : <i32>unchecked(instrLbl1[i]);
        jumped = true;
        break;
      } else if (op == BrilOp.Ret) {
        return unchecked(instrArgCount[i]) > 0 ? v0 : 0;
      }
    }

    if (!jumped && nextBlk < 0) break;
    prevBlk = curBlk;
    curBlk = nextBlk;
  }

  return 0;
}
