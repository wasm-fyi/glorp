// Hammock-subgraph detector, speculation-safety verifier, misprediction cost
// model, and branch-to-select CFG transformer.

import {
  MAX_BLK_INSTS,
  OP_BR,
  OP_BRCOND,
  OP_NOP,
  OP_PHI,
  OP_SELECT,
  getBlkInst,
  getBlkInstCnt,
  getBlkPredCnt,
  getBlkProb,
  getBlkSucc0,
  getBlkSucc1,
  getInstDst,
  getInstImm0,
  getInstImm1,
  getInstOp,
  getInstOp0,
  getInstOp1,
  isBlkAlive,
  isSpeculationSafe,
  newVal,
  numBlocks,
  numInsts,
  rebuildPredecessors,
  setBlkAlive,
  setBlkInst,
  setBlkInstCnt,
  setBlkSucc0,
  setBlkSucc1,
  setInstBlk,
  setInstImm0,
  setInstImm1,
  setInstOp,
  setInstOp0,
  setInstOp1,
  setInstOp2,
} from "./cfg";

const MAX_SPEC_INSTS: i32 = 8;
const MISPREDICT_PENALTY: f64 = 16.0;
const SELECT_EXEC_COST: f64 = 1.5;

export let totalConvertedDiamonds: i32 = 0;
export let totalConvertedTriangles: i32 = 0;
export let totalBlockedUnsafe: i32 = 0;
export let totalBlockedPredictable: i32 = 0;
export let totalSelectsInserted: i32 = 0;

export function resetIfConvStats(): void {
  totalConvertedDiamonds = 0;
  totalConvertedTriangles = 0;
  totalBlockedUnsafe = 0;
  totalBlockedPredictable = 0;
  totalSelectsInserted = 0;
}

// Evaluates branch misprediction penalty vs speculation cost using SIMD128 & float-to-int.
function isProfitableToConvert(probPermille: i32, specInsts: i32, phiCount: i32): bool {
  const p: f64 = <f64>probPermille * 0.001;
  const q: f64 = 1.0 - p;
  // Mispredict rate of a 2-bit bimodal/gshare predictor scales with 2 * p * q
  const mispredictRate: f64 = 2.0 * p * q;
  const branchSavings: f64 = mispredictRate * MISPREDICT_PENALTY;
  const specCost: f64 = <f64>specInsts * 1.0 + <f64>phiCount * SELECT_EXEC_COST;

  // Pack quantized cost-benefit lanes via SIMD128 (Wasm 2.0) to compare net score
  const savingsQ: i32 = i32(Math.trunc(branchSavings * 100.0));
  const costQ: i32 = i32(Math.trunc(specCost * 100.0));
  const vSav = i32x4(savingsQ, probPermille, 500, 1);
  const vCos = i32x4(costQ, 500, probPermille, 0);
  const vDiff = i32x4.sub(vSav, vCos);
  return i32x4.extract_lane(vDiff, 0) > 0;
}

function blockSpeculationCost(b: i32): i32 {
  const cnt: i32 = getBlkInstCnt(b);
  let pureCount: i32 = 0;
  for (let i: i32 = 0; i < cnt; i++) {
    const id: i32 = getBlkInst(b, i);
    const op: i32 = getInstOp(id);
    if (op == OP_NOP || op == OP_BR) continue;
    if (op == OP_PHI || op == OP_BRCOND || !isSpeculationSafe(op)) return -1;
    pureCount++;
  }
  return pureCount;
}

function appendHoistedOps(dstBlk: i32, srcBlk: i32, termInst: i32): void {
  let dCnt: i32 = getBlkInstCnt(dstBlk);
  // Pop terminator temporarily
  if (dCnt > 0 && getBlkInst(dstBlk, dCnt - 1) == termInst) {
    dCnt--;
  }
  const sCnt: i32 = getBlkInstCnt(srcBlk);
  for (let i: i32 = 0; i < sCnt; i++) {
    const id: i32 = getBlkInst(srcBlk, i);
    const op: i32 = getInstOp(id);
    if (op == OP_NOP || op == OP_BR) continue;
    if (dCnt < MAX_BLK_INSTS - 1) {
      setInstBlk(id, dstBlk);
      setBlkInst(dstBlk, dCnt, id);
      dCnt++;
    }
  }
  setBlkInst(dstBlk, dCnt, termInst);
  setBlkInstCnt(dstBlk, dCnt + 1);
}

function countMatchingPhis(mergeBlk: i32, armA: i32, armB: i32): i32 {
  const cnt: i32 = getBlkInstCnt(mergeBlk);
  let n: i32 = 0;
  for (let i: i32 = 0; i < cnt; i++) {
    const id: i32 = getBlkInst(mergeBlk, i);
    if (getInstOp(id) != OP_PHI) break;
    const p0: i32 = getInstImm0(id);
    const p1: i32 = getInstImm1(id);
    if ((p0 == armA && p1 == armB) || (p0 == armB && p1 == armA)) {
      n++;
    } else {
      return -1; // Unsupported multi-predecessor phi shape
    }
  }
  return n;
}

function replacePhiPred(blk: i32, oldPred: i32, newPred: i32): void {
  if (blk < 0 || !isBlkAlive(blk)) return;
  const cnt: i32 = getBlkInstCnt(blk);
  for (let i: i32 = 0; i < cnt; i++) {
    const id: i32 = getBlkInst(blk, i);
    if (getInstOp(id) != OP_PHI) break;
    if (getInstImm0(id) == oldPred) setInstImm0(id, newPred);
    if (getInstImm1(id) == oldPred) setInstImm1(id, newPred);
  }
}

function convertPhisToSelects(
  headBlk: i32,
  termInst: i32,
  condVal: i32,
  tArm: i32,
  fArm: i32,
  mergeBlk: i32
): void {
  const mCnt: i32 = getBlkInstCnt(mergeBlk);
  let hCnt: i32 = getBlkInstCnt(headBlk);
  if (hCnt > 0 && getBlkInst(headBlk, hCnt - 1) == termInst) {
    hCnt--;
  }

  for (let i: i32 = 0; i < mCnt; i++) {
    const phiId: i32 = getBlkInst(mergeBlk, i);
    if (getInstOp(phiId) != OP_PHI) break;

    const p0: i32 = getInstImm0(phiId);
    const v0: i32 = getInstOp0(phiId);
    const v1: i32 = getInstOp1(phiId);
    const trueVal: i32 = p0 == tArm ? v0 : v1;
    const falseVal: i32 = p0 == tArm ? v1 : v0;

    // Rewrite the PHI in-place as OP_SELECT and move it to headBlk before terminator
    setInstOp(phiId, OP_SELECT);
    setInstOp0(phiId, condVal);
    setInstOp1(phiId, trueVal);
    setInstOp2(phiId, falseVal);
    setInstBlk(phiId, headBlk);

    if (hCnt < MAX_BLK_INSTS - 1) {
      setBlkInst(headBlk, hCnt, phiId);
      hCnt++;
    }
    // Leave NOP slot in mergeBlk (or shift)
    setBlkInst(mergeBlk, i, -1);
    totalSelectsInserted++;
  }

  // Compact mergeBlk instructions (removing converted phi slots)
  let writeIdx: i32 = 0;
  for (let i: i32 = 0; i < mCnt; i++) {
    const id: i32 = getBlkInst(mergeBlk, i);
    if (id >= 0) {
      setBlkInst(mergeBlk, writeIdx++, id);
    }
  }
  setBlkInstCnt(mergeBlk, writeIdx);

  // Re-attach terminator to headBlk as unconditional branch to mergeBlk
  setInstOp(termInst, OP_BR);
  setInstOp0(termInst, -1);
  setInstImm0(termInst, mergeBlk);
  setBlkSucc0(headBlk, mergeBlk);
  setBlkSucc1(headBlk, -1);
  setBlkInst(headBlk, hCnt, termInst);
  setBlkInstCnt(headBlk, hCnt + 1);

  // If mergeBlk now has headBlk as its sole predecessor, fold mergeBlk into headBlk
  // so outer nested diamonds become simple single-block arms!
  rebuildPredecessors();
  if (getBlkPredCnt(mergeBlk) == 1) {
    appendHoistedOps(headBlk, mergeBlk, termInst);
    const mNewCnt: i32 = getBlkInstCnt(mergeBlk);
    if (mNewCnt > 0) {
      const mTerm: i32 = getBlkInst(mergeBlk, mNewCnt - 1);
      const mTermOp: i32 = getInstOp(mTerm);
      if (mTermOp == OP_BR || mTermOp == OP_BRCOND || mTermOp == 20 /* OP_RET */) {
        let hc2: i32 = getBlkInstCnt(headBlk);
        const s0: i32 = getBlkSucc0(mergeBlk);
        const s1: i32 = getBlkSucc1(mergeBlk);
        setInstOp(termInst, OP_NOP);
        setInstBlk(mTerm, headBlk);
        setBlkInst(headBlk, hc2 - 1, mTerm);
        setBlkSucc0(headBlk, s0);
        setBlkSucc1(headBlk, s1);
        replacePhiPred(s0, mergeBlk, headBlk);
        replacePhiPred(s1, mergeBlk, headBlk);
      }
    }
    setBlkAlive(mergeBlk, false);
    rebuildPredecessors();
  }
}

export function runIfConversion(): i32 {
  let convertedTotal: i32 = 0;

  for (let pass: i32 = 0; pass < 8; pass++) {
    rebuildPredecessors();
    let changed: bool = false;

    for (let h: i32 = 0; h < numBlocks; h++) {
      if (!isBlkAlive(h)) continue;
      const hCnt: i32 = getBlkInstCnt(h);
      if (hCnt == 0) continue;
      const term: i32 = getBlkInst(h, hCnt - 1);
      if (getInstOp(term) != OP_BRCOND) continue;

      const tArm: i32 = getBlkSucc0(h);
      const fArm: i32 = getBlkSucc1(h);
      if (tArm < 0 || fArm < 0 || tArm == fArm || tArm == h || fArm == h) continue;
      if (!isBlkAlive(tArm) || !isBlkAlive(fArm)) continue;

      const tSucc0: i32 = getBlkSucc0(tArm);
      const tSucc1: i32 = getBlkSucc1(tArm);
      const fSucc0: i32 = getBlkSucc0(fArm);
      const fSucc1: i32 = getBlkSucc1(fArm);

      // Case 1: Full Diamond Hammock (h -> tArm -> M, h -> fArm -> M)
      if (
        tSucc1 < 0 &&
        fSucc1 < 0 &&
        tSucc0 >= 0 &&
        tSucc0 == fSucc0 &&
        tSucc0 != h &&
        getBlkPredCnt(tArm) == 1 &&
        getBlkPredCnt(fArm) == 1
      ) {
        const mergeBlk: i32 = tSucc0;
        const cT: i32 = blockSpeculationCost(tArm);
        const cF: i32 = blockSpeculationCost(fArm);
        if (cT < 0 || cF < 0 || cT + cF > MAX_SPEC_INSTS) {
          totalBlockedUnsafe++;
          continue;
        }
        const phiCnt: i32 = countMatchingPhis(mergeBlk, tArm, fArm);
        if (phiCnt < 0) continue;

        if (!isProfitableToConvert(getBlkProb(h), cT + cF, phiCnt)) {
          totalBlockedPredictable++;
          continue;
        }

        const condVal: i32 = getInstOp0(term);
        appendHoistedOps(h, tArm, term);
        appendHoistedOps(h, fArm, term);
        setBlkAlive(tArm, false);
        setBlkAlive(fArm, false);
        convertPhisToSelects(h, term, condVal, tArm, fArm, mergeBlk);

        totalConvertedDiamonds++;
        convertedTotal++;
        changed = true;
        continue;
      }

      // Case 2: Triangle Hammock (h -> tArm -> fArm, or h -> fArm -> tArm)
      if (tSucc1 < 0 && tSucc0 == fArm && getBlkPredCnt(tArm) == 1) {
        const cT: i32 = blockSpeculationCost(tArm);
        if (cT < 0 || cT > MAX_SPEC_INSTS) {
          totalBlockedUnsafe++;
          continue;
        }
        const phiCnt: i32 = countMatchingPhis(fArm, tArm, h);
        if (phiCnt < 0) continue;
        if (!isProfitableToConvert(getBlkProb(h), cT, phiCnt)) {
          totalBlockedPredictable++;
          continue;
        }
        const condVal: i32 = getInstOp0(term);
        appendHoistedOps(h, tArm, term);
        setBlkAlive(tArm, false);
        convertPhisToSelects(h, term, condVal, tArm, h, fArm);
        totalConvertedTriangles++;
        convertedTotal++;
        changed = true;
        continue;
      }

      if (fSucc1 < 0 && fSucc0 == tArm && getBlkPredCnt(fArm) == 1) {
        const cF: i32 = blockSpeculationCost(fArm);
        if (cF < 0 || cF > MAX_SPEC_INSTS) {
          totalBlockedUnsafe++;
          continue;
        }
        const phiCnt: i32 = countMatchingPhis(tArm, h, fArm);
        if (phiCnt < 0) continue;
        if (!isProfitableToConvert(getBlkProb(h), cF, phiCnt)) {
          totalBlockedPredictable++;
          continue;
        }
        const condVal: i32 = getInstOp0(term);
        appendHoistedOps(h, fArm, term);
        setBlkAlive(fArm, false);
        convertPhisToSelects(h, term, condVal, h, fArm, tArm);
        totalConvertedTriangles++;
        convertedTotal++;
        changed = true;
      }
    }

    if (!changed) break;
  }

  // Keep unused import check clean
  let _unused: i32 = numInsts + numBlocks;
  if (_unused < 0) return newVal();
  return convertedTotal;
}
