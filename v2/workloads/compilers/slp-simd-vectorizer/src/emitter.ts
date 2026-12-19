// Schedule-preserving SIMD128 IR Emitter and backward mark-and-sweep DCE.

import {
  MAX_INSTS,
  OP_ADD_I32,
  OP_LOAD_I32,
  OP_NOP,
  OP_STORE_F32,
  OP_STORE_I32,
  OP_VADD_F32X4,
  OP_VADD_I32X4,
  OP_VBUILD_F32X4,
  OP_VBUILD_I32X4,
  OP_VCONST_F32X4,
  OP_VCONST_I32X4,
  OP_VEXTRACT_F32,
  OP_VEXTRACT_I32,
  OP_VLOAD_F32X4,
  OP_VLOAD_I32X4,
  OP_VSHUFFLE_ALT,
  OP_VSHUFFLE_REV,
  OP_VSPLAT_F32X4,
  OP_VSPLAT_I32X4,
  OP_VSTORE_F32X4,
  OP_VSTORE_I32X4,
  OP_VSUB_F32X4,
  OP_VSUB_I32X4,
  TY_F32,
  TY_F32X4,
  TY_I32,
  TY_I32X4,
  TY_VOID,
  emitInst,
  getArg0,
  getArg1,
  getArg2,
  getArg3,
  getImm0,
  getImm1,
  getOp,
  getTy,
  irLen,
  irReset,
  isUnaryOp,
  opArity,
  scalarToVectorOp,
  scalarTyToVecTy,
  vconstAddI32x4,
} from "./ir";
import {
  SCALAR_TO_LANE,
  SCALAR_TO_NODE,
  TK_ALT_ADDSUB,
  TK_CONSEC_LOAD,
  TK_CONST_VEC,
  TK_GATHER,
  TK_REVERSE_LOAD,
  TK_SPLAT,
  TK_STORE,
  TK_VECTOR_OP,
  setTEmitted,
  tAltMask,
  tChild0,
  tChild1,
  tEmitted,
  tKind,
  tLane,
  tOp,
  tTy,
  treeCount,
} from "./slp_tree";

// Maps old instruction id (in srcBank) -> new instruction id (in dstBank)
const OLD_TO_NEW_RAW: usize = memory.data(MAX_INSTS * 4 + 16);
const OLD_TO_NEW: usize = (OLD_TO_NEW_RAW + 15) & ~15;

// Marks original scalar store seeds that are replaced by VSTORE
const SKIP_INST_RAW: usize = memory.data(MAX_INSTS + 16);
const SKIP_INST: usize = (SKIP_INST_RAW + 15) & ~15;

// Liveness mark array for DCE
const LIVE_MARK_RAW: usize = memory.data(MAX_INSTS + 16);
const LIVE_MARK: usize = (LIVE_MARK_RAW + 15) & ~15;

// Anchor: which original inst triggers emitting the vectorized store (max of the 4 store ids)
let storeAnchor: i32 = -1;
let rootNodeIdx: i32 = -1;

function mapOld(oldId: i32): i32 {
  if (oldId < 0) return -1;
  return load<i32>(OLD_TO_NEW + (<usize>oldId << 2));
}

function ensureScalarEmitted(srcBank: i32, dstBank: i32, oldId: i32): i32 {
  const mapped = mapOld(oldId);
  if (mapped >= 0) return mapped;

  // Emit dependencies first if not yet emitted
  const op = getOp(srcBank, oldId);
  const ar = opArity(op);
  let a0 = getArg0(srcBank, oldId);
  let a1 = getArg1(srcBank, oldId);
  let a2 = getArg2(srcBank, oldId);
  let a3 = getArg3(srcBank, oldId);

  if (ar >= 1 && a0 >= 0) a0 = ensureScalarEmitted(srcBank, dstBank, a0);
  if (ar >= 2 && a1 >= 0) a1 = ensureScalarEmitted(srcBank, dstBank, a1);
  if (ar >= 4) {
    if (a2 >= 0) a2 = ensureScalarEmitted(srcBank, dstBank, a2);
    if (a3 >= 0) a3 = ensureScalarEmitted(srcBank, dstBank, a3);
  }

  const newId = emitInst(
    dstBank,
    op,
    getTy(srcBank, oldId),
    a0, a1, a2, a3,
    getImm0(srcBank, oldId),
    getImm1(srcBank, oldId)
  );
  store<i32>(OLD_TO_NEW + (<usize>oldId << 2), newId);
  return newId;
}

function emitTreeNodeRec(srcBank: i32, dstBank: i32, idx: i32): i32 {
  const already = tEmitted(idx);
  if (already >= 0) return already;

  const k = tKind(idx);
  const ty = tTy(idx);
  const vty = scalarTyToVecTy(ty);
  let outId: i32 = -1;

  if (k == TK_CONST_VEC) {
    const c0 = getImm0(srcBank, tLane(idx, 0));
    const c1 = getImm0(srcBank, tLane(idx, 1));
    const c2 = getImm0(srcBank, tLane(idx, 2));
    const c3 = getImm0(srcBank, tLane(idx, 3));
    const poolIdx = vconstAddI32x4(c0, c1, c2, c3);
    const vop = ty == TY_I32 ? OP_VCONST_I32X4 : OP_VCONST_F32X4;
    outId = emitInst(dstBank, vop, vty, -1, -1, -1, -1, poolIdx, 0);
  } else if (k == TK_SPLAT) {
    const sId = ensureScalarEmitted(srcBank, dstBank, tLane(idx, 0));
    const vop = ty == TY_I32 ? OP_VSPLAT_I32X4 : OP_VSPLAT_F32X4;
    outId = emitInst(dstBank, vop, vty, sId, -1, -1, -1, 0, 0);
  } else if (k == TK_CONSEC_LOAD) {
    const l0 = tLane(idx, 0);
    const base = getImm0(srcBank, l0);
    const off = getImm1(srcBank, l0);
    const vop = tOp(idx) == OP_LOAD_I32 ? OP_VLOAD_I32X4 : OP_VLOAD_F32X4;
    outId = emitInst(dstBank, vop, vty, -1, -1, -1, -1, base, off);
  } else if (k == TK_REVERSE_LOAD) {
    const l3 = tLane(idx, 3); // lowest offset is lane 3 for reversed loads
    const base = getImm0(srcBank, l3);
    const off = getImm1(srcBank, l3);
    const vop = tOp(idx) == OP_LOAD_I32 ? OP_VLOAD_I32X4 : OP_VLOAD_F32X4;
    const loaded = emitInst(dstBank, vop, vty, -1, -1, -1, -1, base, off);
    outId = emitInst(dstBank, OP_VSHUFFLE_REV, vty, loaded, -1, -1, -1, 0, 0);
  } else if (k == TK_GATHER) {
    const s0 = ensureScalarEmitted(srcBank, dstBank, tLane(idx, 0));
    const s1 = ensureScalarEmitted(srcBank, dstBank, tLane(idx, 1));
    const s2 = ensureScalarEmitted(srcBank, dstBank, tLane(idx, 2));
    const s3 = ensureScalarEmitted(srcBank, dstBank, tLane(idx, 3));
    const vop = ty == TY_I32 ? OP_VBUILD_I32X4 : OP_VBUILD_F32X4;
    outId = emitInst(dstBank, vop, vty, s0, s1, s2, s3, 0, 0);
  } else if (k == TK_VECTOR_OP) {
    const sop = tOp(idx);
    const vop = scalarToVectorOp(sop);
    const lhs = emitTreeNodeRec(srcBank, dstBank, tChild0(idx));
    if (isUnaryOp(sop)) {
      outId = emitInst(dstBank, vop, vty, lhs, -1, -1, -1, 0, 0);
    } else {
      const rhs = emitTreeNodeRec(srcBank, dstBank, tChild1(idx));
      outId = emitInst(dstBank, vop, vty, lhs, rhs, -1, -1, 0, 0);
    }
  } else if (k == TK_ALT_ADDSUB) {
    const lhs = emitTreeNodeRec(srcBank, dstBank, tChild0(idx));
    const rhs = emitTreeNodeRec(srcBank, dstBank, tChild1(idx));
    const isInt = tOp(idx) == OP_ADD_I32;
    const vadd = emitInst(dstBank, isInt ? OP_VADD_I32X4 : OP_VADD_F32X4, vty, lhs, rhs, -1, -1, 0, 0);
    const vsub = emitInst(dstBank, isInt ? OP_VSUB_I32X4 : OP_VSUB_F32X4, vty, lhs, rhs, -1, -1, 0, 0);
    outId = emitInst(dstBank, OP_VSHUFFLE_ALT, vty, vadd, vsub, -1, -1, tAltMask(idx), 0);
  } else if (k == TK_STORE) {
    const valVec = emitTreeNodeRec(srcBank, dstBank, tChild0(idx));
    const s0 = tLane(idx, 0);
    const base = getImm0(srcBank, s0);
    const off = getImm1(srcBank, s0);
    const vop = tOp(idx) == OP_STORE_I32 ? OP_VSTORE_I32X4 : OP_VSTORE_F32X4;
    outId = emitInst(dstBank, vop, TY_VOID, valVec, -1, -1, -1, base, off);
  }

  setTEmitted(idx, outId);
  return outId;
}

/**
 * Lowers the accepted SLP tree (rooted at `rootIdx`) from `srcBank` into `dstBank`,
 * preserving all other instructions and replacing the 4 scalar seed stores with a VSTORE.
 */
export function applySlpTreeToIR(srcBank: i32, dstBank: i32, rootIdx: i32): void {
  irReset(dstBank);
  const n = irLen(srcBank);
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(OLD_TO_NEW + (<usize>i << 2), -1);
    store<u8>(SKIP_INST + <usize>i, 0);
  }
  for (let t: i32 = 0; t < treeCount; t++) {
    setTEmitted(t, -1);
  }

  // Mark the 4 seed stores as replaced and find their latest schedule anchor
  const s0 = tLane(rootIdx, 0);
  const s1 = tLane(rootIdx, 1);
  const s2 = tLane(rootIdx, 2);
  const s3 = tLane(rootIdx, 3);
  store<u8>(SKIP_INST + <usize>s0, 1);
  store<u8>(SKIP_INST + <usize>s1, 1);
  store<u8>(SKIP_INST + <usize>s2, 1);
  store<u8>(SKIP_INST + <usize>s3, 1);

  storeAnchor = s0;
  if (s1 > storeAnchor) storeAnchor = s1;
  if (s2 > storeAnchor) storeAnchor = s2;
  if (s3 > storeAnchor) storeAnchor = s3;
  rootNodeIdx = rootIdx;

  for (let i: i32 = 0; i < n; i++) {
    if (i == storeAnchor) {
      // Emit the entire vectorized SLP tree and its VSTORE right at the anchor point
      emitTreeNodeRec(srcBank, dstBank, rootNodeIdx);
      continue;
    }
    if (load<u8>(SKIP_INST + <usize>i) != 0) {
      continue;
    }
    if (mapOld(i) >= 0) {
      continue;
    }
    // Emit non-skipped instruction (DCE will remove any scalar ops made dead by vectorization)
    ensureScalarEmitted(srcBank, dstBank, i);
  }

  // Remap any external uses of vectorized scalars to VEXTRACT if their vector node was emitted
  // (already safe because original scalar was kept if live, and DCE drops dead scalars!).
}

/**
 * Backward mark-and-sweep Dead Code Elimination from `srcBank` into `dstBank`.
 * Keeps all side-effecting instructions (STORE / VSTORE) and their transitive SSA dependencies.
 */
export function runDCE(srcBank: i32, dstBank: i32): i32 {
  const n = irLen(srcBank);
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(LIVE_MARK + <usize>i, 0);
    store<i32>(OLD_TO_NEW + (<usize>i << 2), -1);
  }

  // Seed liveness from all memory stores
  for (let i: i32 = n - 1; i >= 0; i--) {
    const op = getOp(srcBank, i);
    if (op == OP_STORE_I32 || op == OP_STORE_F32 || op == OP_VSTORE_I32X4 || op == OP_VSTORE_F32X4) {
      store<u8>(LIVE_MARK + <usize>i, 1);
    }
    if (load<u8>(LIVE_MARK + <usize>i) != 0) {
      const ar = opArity(op);
      if (ar >= 1) {
        const a0 = getArg0(srcBank, i);
        if (a0 >= 0) store<u8>(LIVE_MARK + <usize>a0, 1);
      }
      if (ar >= 2) {
        const a1 = getArg1(srcBank, i);
        if (a1 >= 0) store<u8>(LIVE_MARK + <usize>a1, 1);
      }
      if (ar >= 4) {
        const a2 = getArg2(srcBank, i);
        const a3 = getArg3(srcBank, i);
        if (a2 >= 0) store<u8>(LIVE_MARK + <usize>a2, 1);
        if (a3 >= 0) store<u8>(LIVE_MARK + <usize>a3, 1);
      }
    }
  }

  irReset(dstBank);
  let removed: i32 = 0;
  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(LIVE_MARK + <usize>i) == 0) {
      removed++;
      continue;
    }
    const op = getOp(srcBank, i);
    const ar = opArity(op);
    const a0 = ar >= 1 ? mapOld(getArg0(srcBank, i)) : -1;
    const a1 = ar >= 2 ? mapOld(getArg1(srcBank, i)) : -1;
    const a2 = ar >= 4 ? mapOld(getArg2(srcBank, i)) : -1;
    const a3 = ar >= 4 ? mapOld(getArg3(srcBank, i)) : -1;
    const newId = emitInst(
      dstBank,
      op,
      getTy(srcBank, i),
      a0, a1, a2, a3,
      getImm0(srcBank, i),
      getImm1(srcBank, i)
    );
    store<i32>(OLD_TO_NEW + (<usize>i << 2), newId);
  }
  return removed;
}
