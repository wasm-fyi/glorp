// Deterministic CFG corpus exercising diamond, triangle, nested, predictable,
// and unsafe-to-speculate hammock subgraphs.

import {
  OP_ADD,
  OP_AND,
  OP_ARG,
  OP_BR,
  OP_BRCOND,
  OP_CONST,
  OP_DIV,
  OP_LOAD,
  OP_MUL,
  OP_OR,
  OP_PHI,
  OP_RET,
  OP_SEQ,
  OP_SHL,
  OP_SHR,
  OP_SLT,
  OP_STORE,
  OP_SUB,
  OP_XOR,
  emitInst,
  newBlock,
  newVal,
  resetIR,
  setBlkProb,
} from "./cfg";

// Case 0: Unpredictable diamond computing clamp-like weighted transform
function buildUnpredictableDiamond(seed: i32): void {
  resetIR();
  const bEntry = newBlock();
  const bTrue = newBlock();
  const bFalse = newBlock();
  const bMerge = newBlock();

  const a0 = newVal();
  const a1 = newVal();
  const a2 = newVal();
  const c1 = newVal();
  const cond = newVal();
  const vT1 = newVal();
  const vT2 = newVal();
  const vF1 = newVal();
  const vF2 = newVal();
  const vPhi = newVal();
  const vOut = newVal();

  emitInst(bEntry, OP_ARG, a0, -1, -1, -1, 0, 0);
  emitInst(bEntry, OP_ARG, a1, -1, -1, -1, 1, 0);
  emitInst(bEntry, OP_ARG, a2, -1, -1, -1, 2, 0);
  emitInst(bEntry, OP_CONST, c1, -1, -1, -1, (seed & 15) + 3, 0);
  emitInst(bEntry, OP_SLT, cond, a0, a1, -1, 0, 0);
  setBlkProb(bEntry, 510);
  emitInst(bEntry, OP_BRCOND, -1, cond, -1, -1, bTrue, bFalse);

  emitInst(bTrue, OP_ADD, vT1, a1, c1, -1, 0, 0);
  emitInst(bTrue, OP_XOR, vT2, vT1, a2, -1, 0, 0);
  emitInst(bTrue, OP_BR, -1, -1, -1, -1, bMerge, 0);

  emitInst(bFalse, OP_SUB, vF1, a0, c1, -1, 0, 0);
  emitInst(bFalse, OP_MUL, vF2, vF1, c1, -1, 0, 0);
  emitInst(bFalse, OP_BR, -1, -1, -1, -1, bMerge, 0);

  emitInst(bMerge, OP_PHI, vPhi, vT2, vF2, -1, bTrue, bFalse);
  emitInst(bMerge, OP_ADD, vOut, vPhi, a2, -1, 0, 0);
  emitInst(bMerge, OP_RET, -1, vOut, -1, -1, 0, 0);
}

// Case 1: Nested 2-level unpredictable diamond inside diamond (collapses over 2 passes)
function buildNestedDiamonds(seed: i32): void {
  resetIR();
  const b0 = newBlock(); // 0
  const b1 = newBlock(); // 1 (outer true)
  const b2 = newBlock(); // 2 (outer false)
  const b3 = newBlock(); // 3 (inner true of b1)
  const b4 = newBlock(); // 4 (inner false of b1)
  const b5 = newBlock(); // 5 (inner merge)
  const b6 = newBlock(); // 6 (outer merge)

  const a0 = newVal();
  const a1 = newVal();
  const a2 = newVal();
  const a3 = newVal();
  const cK = newVal();
  const cMask = newVal();
  const cOuter = newVal();
  const cInner = newVal();
  const v3 = newVal();
  const v4 = newVal();
  const vPhiIn = newVal();
  const v2a = newVal();
  const v2b = newVal();
  const vPhiOut = newVal();

  emitInst(b0, OP_ARG, a0, -1, -1, -1, 0, 0);
  emitInst(b0, OP_ARG, a1, -1, -1, -1, 1, 0);
  emitInst(b0, OP_ARG, a2, -1, -1, -1, 2, 0);
  emitInst(b0, OP_ARG, a3, -1, -1, -1, 3, 0);
  emitInst(b0, OP_CONST, cK, -1, -1, -1, (seed & 31) + 7, 0);
  emitInst(b0, OP_CONST, cMask, -1, -1, -1, 1, 0);
  emitInst(b0, OP_AND, cOuter, a0, cMask, -1, 0, 0);
  setBlkProb(b0, 495);
  emitInst(b0, OP_BRCOND, -1, cOuter, -1, -1, b1, b2);

  emitInst(b1, OP_SLT, cInner, a1, a2, -1, 0, 0);
  setBlkProb(b1, 520);
  emitInst(b1, OP_BRCOND, -1, cInner, -1, -1, b3, b4);

  emitInst(b3, OP_ADD, v3, a2, cK, -1, 0, 0);
  emitInst(b3, OP_BR, -1, -1, -1, -1, b5, 0);

  emitInst(b4, OP_SUB, v4, a3, cK, -1, 0, 0);
  emitInst(b4, OP_BR, -1, -1, -1, -1, b5, 0);

  emitInst(b5, OP_PHI, vPhiIn, v3, v4, -1, b3, b4);
  emitInst(b5, OP_BR, -1, -1, -1, -1, b6, 0);

  emitInst(b2, OP_OR, v2a, a1, a3, -1, 0, 0);
  emitInst(b2, OP_XOR, v2b, v2a, cK, -1, 0, 0);
  emitInst(b2, OP_BR, -1, -1, -1, -1, b6, 0);

  emitInst(b6, OP_PHI, vPhiOut, vPhiIn, v2b, -1, b5, b2);
  emitInst(b6, OP_RET, -1, vPhiOut, -1, -1, 0, 0);
}

// Case 2: Unsafe diamond with guarded OP_DIV (MUST NOT speculate)
function buildUnsafeDivDiamond(seed: i32): void {
  resetIR();
  const b0 = newBlock();
  const bSafeDiv = newBlock();
  const bZeroAlt = newBlock();
  const bMerge = newBlock();

  const a0 = newVal();
  const a1 = newVal();
  const cZero = newVal();
  const cAlt = newVal();
  const cond = newVal();
  const q = newVal();
  const alt = newVal();
  const phi = newVal();

  emitInst(b0, OP_ARG, a0, -1, -1, -1, 0, 0);
  emitInst(b0, OP_ARG, a1, -1, -1, -1, 1, 0);
  emitInst(b0, OP_CONST, cZero, -1, -1, -1, 0, 0);
  emitInst(b0, OP_CONST, cAlt, -1, -1, -1, seed + 9, 0);
  emitInst(b0, OP_SEQ, cond, a1, cZero, -1, 0, 0);
  setBlkProb(b0, 500);
  emitInst(b0, OP_BRCOND, -1, cond, -1, -1, bZeroAlt, bSafeDiv);

  emitInst(bZeroAlt, OP_ADD, alt, a0, cAlt, -1, 0, 0);
  emitInst(bZeroAlt, OP_BR, -1, -1, -1, -1, bMerge, 0);

  emitInst(bSafeDiv, OP_DIV, q, a0, a1, -1, 0, 0); // Traps if a1 == 0!
  emitInst(bSafeDiv, OP_BR, -1, -1, -1, -1, bMerge, 0);

  emitInst(bMerge, OP_PHI, phi, alt, q, -1, bZeroAlt, bSafeDiv);
  emitInst(bMerge, OP_RET, -1, phi, -1, -1, 0, 0);
}

// Case 3: Unsafe diamond with side-effecting OP_STORE / OP_LOAD (MUST NOT speculate)
function buildUnsafeMemoryDiamond(seed: i32): void {
  resetIR();
  const b0 = newBlock();
  const bT = newBlock();
  const bF = newBlock();
  const bM = newBlock();

  const a0 = newVal();
  const a1 = newVal();
  const cOne = newVal();
  const cond = newVal();
  const vL = newVal();
  const vF = newVal();
  const vPhi = newVal();

  emitInst(b0, OP_ARG, a0, -1, -1, -1, 0, 0);
  emitInst(b0, OP_ARG, a1, -1, -1, -1, 1, 0);
  emitInst(b0, OP_CONST, cOne, -1, -1, -1, 1, 0);
  emitInst(b0, OP_AND, cond, a0, cOne, -1, 0, 0);
  setBlkProb(b0, 500);
  emitInst(b0, OP_BRCOND, -1, cond, -1, -1, bT, bF);

  emitInst(bT, OP_STORE, a0, a1, -1, -1, 0, 0);
  emitInst(bT, OP_LOAD, vL, a0, -1, -1, 0, 0);
  emitInst(bT, OP_BR, -1, -1, -1, -1, bM, 0);

  emitInst(bF, OP_ADD, vF, a1, cOne, -1, 0, 0);
  emitInst(bF, OP_BR, -1, -1, -1, -1, bM, 0);

  emitInst(bM, OP_PHI, vPhi, vL, vF, -1, bT, bF);
  emitInst(bM, OP_RET, -1, vPhi, -1, -1, 0, 0);
}

// Case 4: Highly predictable diamond (98% taken) with expensive arms -> keep branch!
function buildPredictableDiamond(seed: i32): void {
  resetIR();
  const b0 = newBlock();
  const bFast = newBlock();
  const bSlow = newBlock();
  const bM = newBlock();

  const a0 = newVal();
  const a1 = newVal();
  const c7 = newVal();
  const cond = newVal();
  const f1 = newVal();
  const s1 = newVal();
  const s2 = newVal();
  const s3 = newVal();
  const s4 = newVal();
  const phi = newVal();

  emitInst(b0, OP_ARG, a0, -1, -1, -1, 0, 0);
  emitInst(b0, OP_ARG, a1, -1, -1, -1, 1, 0);
  emitInst(b0, OP_CONST, c7, -1, -1, -1, (seed & 7) + 3, 0);
  emitInst(b0, OP_SLT, cond, a0, a1, -1, 0, 0);
  setBlkProb(b0, 980);
  emitInst(b0, OP_BRCOND, -1, cond, -1, -1, bFast, bSlow);

  emitInst(bFast, OP_ADD, f1, a0, c7, -1, 0, 0);
  emitInst(bFast, OP_BR, -1, -1, -1, -1, bM, 0);

  emitInst(bSlow, OP_MUL, s1, a0, a1, -1, 0, 0);
  emitInst(bSlow, OP_SHL, s2, s1, c7, -1, 0, 0);
  emitInst(bSlow, OP_SHR, s3, s2, c7, -1, 0, 0);
  emitInst(bSlow, OP_XOR, s4, s3, a1, -1, 0, 0);
  emitInst(bSlow, OP_BR, -1, -1, -1, -1, bM, 0);

  emitInst(bM, OP_PHI, phi, f1, s4, -1, bFast, bSlow);
  emitInst(bM, OP_RET, -1, phi, -1, -1, 0, 0);
}

// Case 5: Triangle hammock (conditional negation / bit-mix)
function buildTriangleHammock(seed: i32): void {
  resetIR();
  const b0 = newBlock();
  const bT = newBlock();
  const bM = newBlock();

  const a0 = newVal();
  const a1 = newVal();
  const cZero = newVal();
  const cMix = newVal();
  const cond = newVal();
  const vSub = newVal();
  const vXor = newVal();
  const phi = newVal();

  emitInst(b0, OP_ARG, a0, -1, -1, -1, 0, 0);
  emitInst(b0, OP_ARG, a1, -1, -1, -1, 1, 0);
  emitInst(b0, OP_CONST, cZero, -1, -1, -1, 0, 0);
  emitInst(b0, OP_CONST, cMix, -1, -1, -1, seed * 13 + 5, 0);
  emitInst(b0, OP_SLT, cond, a0, cZero, -1, 0, 0);
  setBlkProb(b0, 480);
  emitInst(b0, OP_BRCOND, -1, cond, -1, -1, bT, bM);

  emitInst(bT, OP_SUB, vSub, cZero, a0, -1, 0, 0);
  emitInst(bT, OP_XOR, vXor, vSub, cMix, -1, 0, 0);
  emitInst(bT, OP_BR, -1, -1, -1, -1, bM, 0);

  emitInst(bM, OP_PHI, phi, vXor, a0, -1, bT, b0);
  emitInst(bM, OP_ADD, vSub, phi, a1, -1, 0, 0);
  emitInst(bM, OP_RET, -1, vSub, -1, -1, 0, 0);
}

export function buildCase(kind: i32, seed: i32): void {
  if (kind == 0) buildUnpredictableDiamond(seed);
  else if (kind == 1) buildNestedDiamonds(seed);
  else if (kind == 2) buildUnsafeDivDiamond(seed);
  else if (kind == 3) buildUnsafeMemoryDiamond(seed);
  else if (kind == 4) buildPredictableDiamond(seed);
  else buildTriangleHammock(seed);
}
