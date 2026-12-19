// Bottom-up SLP Isomorphism Tree Matcher with commutative operand reordering,
// alternating add/sub detection, reverse/consecutive load recognition, and CSE sharing.

import {
  MAX_INSTS,
  OP_ADD_F32,
  OP_ADD_I32,
  OP_CONST_F32,
  OP_CONST_I32,
  OP_LOAD_F32,
  OP_LOAD_I32,
  OP_STORE_F32,
  OP_STORE_I32,
  OP_SUB_F32,
  OP_SUB_I32,
  getArg0,
  getArg1,
  getImm0,
  getImm1,
  getOp,
  getTy,
  irLen,
  isBinaryOp,
  isCommutative,
  isScalarLoad,
  isUnaryOp,
} from "./ir";
import { hasLoadBundleHazard } from "./alias";

export const MAX_TREE_NODES: i32 = 512;

// SLP Tree Entry kinds
export const TK_STORE: i32 = 1;
export const TK_VECTOR_OP: i32 = 2;     // Isomorphic unary/binary op across all 4 lanes
export const TK_ALT_ADDSUB: i32 = 3;    // Alternating (+,-,+,-) or (-,+,-,+) -> vadd + vsub + shuffle
export const TK_CONSEC_LOAD: i32 = 4;   // 4 consecutive loads [off, off+4, off+8, off+12]
export const TK_REVERSE_LOAD: i32 = 5;  // 4 reversed loads [off+12, off+8, off+4, off]
export const TK_SPLAT: i32 = 6;         // All 4 lanes refer to the exact same scalar SSA id
export const TK_CONST_VEC: i32 = 7;     // All 4 lanes are scalar constants
export const TK_GATHER: i32 = 8;        // Non-isomorphic or strided scalars packed via VBUILD

// TreeEntry layout: 12 * i32 = 48 bytes per entry
// [0..3]: lane0..lane3 (original scalar inst ids)
// [4]: kind
// [5]: scalarOp (for VECTOR_OP / ALT_ADDSUB primary op / STORE)
// [6]: scalarTy (TY_I32 or TY_F32)
// [7]: child0 (tree node index or -1)
// [8]: child1 (tree node index or -1)
// [9]: altMask (bitmask of lanes using SUB in TK_ALT_ADDSUB)
// [10]: emittedId (vector SSA id in bank 1, populated by emitter)
// [11]: extUses (number of external scalar uses outside this SLP tree)
const NODE_STRIDE: usize = 48;
const TREE_RAW: usize = memory.data(MAX_TREE_NODES * 48 + 16);
export const TREE_BUF: usize = (TREE_RAW + 15) & ~15;
export let treeCount: i32 = 0;

// Maps original scalar instruction -> owning SLP tree node (-1 if not vectorized in current tree)
const SCALAR_TO_NODE_RAW: usize = memory.data(MAX_INSTS * 4 + 16);
export const SCALAR_TO_NODE: usize = (SCALAR_TO_NODE_RAW + 15) & ~15;
const SCALAR_TO_LANE_RAW: usize = memory.data(MAX_INSTS * 4 + 16);
export const SCALAR_TO_LANE: usize = (SCALAR_TO_LANE_RAW + 15) & ~15;

// Global count of scalar uses per instruction (for external-use cost accounting)
const USE_COUNT_RAW: usize = memory.data(MAX_INSTS * 4 + 16);
const USE_COUNT: usize = (USE_COUNT_RAW + 15) & ~15;
const TREE_USE_COUNT_RAW: usize = memory.data(MAX_INSTS * 4 + 16);
const TREE_USE_COUNT: usize = (TREE_USE_COUNT_RAW + 15) & ~15;

@inline export function nodePtr(idx: i32): usize {
  return TREE_BUF + <usize>idx * NODE_STRIDE;
}

@inline export function tLane(idx: i32, lane: i32): i32 {
  return load<i32>(nodePtr(idx) + (<usize>lane << 2));
}
@inline export function tKind(idx: i32): i32 { return load<i32>(nodePtr(idx) + 16); }
@inline export function tOp(idx: i32): i32 { return load<i32>(nodePtr(idx) + 20); }
@inline export function tTy(idx: i32): i32 { return load<i32>(nodePtr(idx) + 24); }
@inline export function tChild0(idx: i32): i32 { return load<i32>(nodePtr(idx) + 28); }
@inline export function tChild1(idx: i32): i32 { return load<i32>(nodePtr(idx) + 32); }
@inline export function tAltMask(idx: i32): i32 { return load<i32>(nodePtr(idx) + 36); }
@inline export function tEmitted(idx: i32): i32 { return load<i32>(nodePtr(idx) + 40); }
@inline export function tExtUses(idx: i32): i32 { return load<i32>(nodePtr(idx) + 44); }

@inline export function setTEmitted(idx: i32, id: i32): void {
  store<i32>(nodePtr(idx) + 40, id);
}

export function computeUseCounts(bank: i32): void {
  const n = irLen(bank);
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(USE_COUNT + (<usize>i << 2), 0);
  }
  for (let i: i32 = 0; i < n; i++) {
    const a0 = getArg0(bank, i);
    const a1 = getArg1(bank, i);
    if (a0 >= 0) store<i32>(USE_COUNT + (<usize>a0 << 2), load<i32>(USE_COUNT + (<usize>a0 << 2)) + 1);
    if (a1 >= 0) store<i32>(USE_COUNT + (<usize>a1 << 2), load<i32>(USE_COUNT + (<usize>a1 << 2)) + 1);
  }
}

export function resetTree(bank: i32): void {
  treeCount = 0;
  const n = irLen(bank);
  for (let i: i32 = 0; i < n; i++) {
    store<i32>(SCALAR_TO_NODE + (<usize>i << 2), -1);
    store<i32>(SCALAR_TO_LANE + (<usize>i << 2), -1);
    store<i32>(TREE_USE_COUNT + (<usize>i << 2), 0);
  }
}

function addTreeNode(
  l0: i32, l1: i32, l2: i32, l3: i32,
  kind: i32,
  op: i32,
  ty: i32,
  c0: i32,
  c1: i32,
  altMask: i32
): i32 {
  const idx = treeCount;
  treeCount = idx + 1;
  const p = nodePtr(idx);
  store<i32>(p, l0);
  store<i32>(p + 4, l1);
  store<i32>(p + 8, l2);
  store<i32>(p + 12, l3);
  store<i32>(p + 16, kind);
  store<i32>(p + 20, op);
  store<i32>(p + 24, ty);
  store<i32>(p + 28, c0);
  store<i32>(p + 32, c1);
  store<i32>(p + 36, altMask);
  store<i32>(p + 40, -1);
  store<i32>(p + 44, 0);

  if (kind != TK_GATHER && kind != TK_SPLAT) {
    store<i32>(SCALAR_TO_NODE + (<usize>l0 << 2), idx);
    store<i32>(SCALAR_TO_NODE + (<usize>l1 << 2), idx);
    store<i32>(SCALAR_TO_NODE + (<usize>l2 << 2), idx);
    store<i32>(SCALAR_TO_NODE + (<usize>l3 << 2), idx);
    store<i32>(SCALAR_TO_LANE + (<usize>l0 << 2), 0);
    store<i32>(SCALAR_TO_LANE + (<usize>l1 << 2), 1);
    store<i32>(SCALAR_TO_LANE + (<usize>l2 << 2), 2);
    store<i32>(SCALAR_TO_LANE + (<usize>l3 << 2), 3);
  }
  return idx;
}

/**
 * Checks if an identical 4-lane bundle already exists in the current SLP tree (DAG reuse!).
 */
function findExistingBundle(l0: i32, l1: i32, l2: i32, l3: i32): i32 {
  for (let i: i32 = 0; i < treeCount; i++) {
    if (tLane(i, 0) == l0 && tLane(i, 1) == l1 && tLane(i, 2) == l2 && tLane(i, 3) == l3) {
      return i;
    }
  }
  return -1;
}

/**
 * Scores how "vector-friendly" a 4-lane operand bundle [a0, a1, a2, a3] is,
 * used by commutative operand reordering to maximize consecutive loads and splats.
 */
function scoreOperandBundle(bank: i32, a0: i32, a1: i32, a2: i32, a3: i32): i32 {
  // Uniform splat is best (+16)
  if (a0 == a1 && a1 == a2 && a2 == a3) return 16;

  const op0 = getOp(bank, a0);
  const op1 = getOp(bank, a1);
  const op2 = getOp(bank, a2);
  const op3 = getOp(bank, a3);

  // All 4 constants (+12)
  if ((op0 == OP_CONST_I32 || op0 == OP_CONST_F32) && op0 == op1 && op1 == op2 && op2 == op3) {
    return 12;
  }

  // Consecutive or reverse loads (+14 / +11)
  if (isScalarLoad(op0) && op0 == op1 && op1 == op2 && op2 == op3) {
    const b0 = getImm0(bank, a0);
    if (getImm0(bank, a1) == b0 && getImm0(bank, a2) == b0 && getImm0(bank, a3) == b0) {
      const o0 = getImm1(bank, a0);
      const o1 = getImm1(bank, a1);
      const o2 = getImm1(bank, a2);
      const o3 = getImm1(bank, a3);
      if (o1 == o0 + 4 && o2 == o0 + 8 && o3 == o0 + 12) return 14;
      if (o1 == o0 - 4 && o2 == o0 - 8 && o3 == o0 - 12) return 11;
    }
  }

  // All 4 have the exact same opcode (+8)
  if (op0 == op1 && op1 == op2 && op2 == op3) return 8;

  // Partial opcode matches (+2 per matching pair)
  let score: i32 = 0;
  if (op0 == op1) score += 2;
  if (op2 == op3) score += 2;
  if (op0 == op2) score += 2;
  return score;
}

/**
 * Checks whether 4 instructions form an alternating Add/Sub pattern (e.g. +,-,+,- or -,+,-,+).
 * Returns the 4-bit SUB mask if valid (must be 0b1010 or 0b0101), or 0 otherwise.
 */
function detectAltAddSub(op0: i32, op1: i32, op2: i32, op3: i32): i32 {
  const isInt =
    (op0 == OP_ADD_I32 || op0 == OP_SUB_I32) &&
    (op1 == OP_ADD_I32 || op1 == OP_SUB_I32) &&
    (op2 == OP_ADD_I32 || op2 == OP_SUB_I32) &&
    (op3 == OP_ADD_I32 || op3 == OP_SUB_I32);
  const isFlt =
    (op0 == OP_ADD_F32 || op0 == OP_SUB_F32) &&
    (op1 == OP_ADD_F32 || op1 == OP_SUB_F32) &&
    (op2 == OP_ADD_F32 || op2 == OP_SUB_F32) &&
    (op3 == OP_ADD_F32 || op3 == OP_SUB_F32);
  if (!isInt && !isFlt) return 0;

  const subOp = isInt ? OP_SUB_I32 : OP_SUB_F32;
  let mask: i32 = 0;
  if (op0 == subOp) mask |= 1;
  if (op1 == subOp) mask |= 2;
  if (op2 == subOp) mask |= 4;
  if (op3 == subOp) mask |= 8;
  // Require genuine alternating pattern (0b1010 = 10 or 0b0101 = 5)
  if (mask == 10 || mask == 5) return mask;
  return 0;
}

function buildBundleRec(bank: i32, v0: i32, v1: i32, v2: i32, v3: i32, depth: i32, anchorIdx: i32): i32 {
  // Reuse already built identical bundle (DAG sharing inside SLP tree!)
  const existing = findExistingBundle(v0, v1, v2, v3);
  if (existing >= 0) return existing;

  const ty0 = getTy(bank, v0);
  if (treeCount >= MAX_TREE_NODES - 4 || depth > 24) {
    return addTreeNode(v0, v1, v2, v3, TK_GATHER, 0, ty0, -1, -1, 0);
  }

  // 1. Uniform splat check
  if (v0 == v1 && v1 == v2 && v2 == v3) {
    return addTreeNode(v0, v1, v2, v3, TK_SPLAT, 0, ty0, -1, -1, 0);
  }

  // 2. Reject if any lane is duplicated in a non-splat bundle or already owned by another bundle
  if (
    v0 == v1 || v0 == v2 || v0 == v3 || v1 == v2 || v1 == v3 || v2 == v3 ||
    load<i32>(SCALAR_TO_NODE + (<usize>v0 << 2)) >= 0 ||
    load<i32>(SCALAR_TO_NODE + (<usize>v1 << 2)) >= 0 ||
    load<i32>(SCALAR_TO_NODE + (<usize>v2 << 2)) >= 0 ||
    load<i32>(SCALAR_TO_NODE + (<usize>v3 << 2)) >= 0
  ) {
    return addTreeNode(v0, v1, v2, v3, TK_GATHER, 0, ty0, -1, -1, 0);
  }

  const op0 = getOp(bank, v0);
  const op1 = getOp(bank, v1);
  const op2 = getOp(bank, v2);
  const op3 = getOp(bank, v3);

  // 3. All 4 constants -> VCONST
  if ((op0 == OP_CONST_I32 || op0 == OP_CONST_F32) && op0 == op1 && op1 == op2 && op2 == op3) {
    return addTreeNode(v0, v1, v2, v3, TK_CONST_VEC, op0, ty0, -1, -1, 0);
  }

  // 4. Consecutive or Reverse 4-lane memory load
  if (isScalarLoad(op0) && op0 == op1 && op1 == op2 && op2 == op3) {
    const b0 = getImm0(bank, v0);
    if (getImm0(bank, v1) == b0 && getImm0(bank, v2) == b0 && getImm0(bank, v3) == b0) {
      const o0 = getImm1(bank, v0);
      const o1 = getImm1(bank, v1);
      const o2 = getImm1(bank, v2);
      const o3 = getImm1(bank, v3);
      if (o1 == o0 + 4 && o2 == o0 + 8 && o3 == o0 + 12) {
        if (!hasLoadBundleHazard(bank, v0, v1, v2, v3, anchorIdx)) {
          return addTreeNode(v0, v1, v2, v3, TK_CONSEC_LOAD, op0, ty0, -1, -1, 0);
        }
      } else if (o1 == o0 - 4 && o2 == o0 - 8 && o3 == o0 - 12) {
        if (!hasLoadBundleHazard(bank, v0, v1, v2, v3, anchorIdx)) {
          return addTreeNode(v0, v1, v2, v3, TK_REVERSE_LOAD, op0, ty0, -1, -1, 0);
        }
      }
    }
    return addTreeNode(v0, v1, v2, v3, TK_GATHER, 0, ty0, -1, -1, 0);
  }

  // 5. Isomorphic unary op
  if (isUnaryOp(op0) && op0 == op1 && op1 == op2 && op2 == op3) {
    const nodeIdx = addTreeNode(v0, v1, v2, v3, TK_VECTOR_OP, op0, ty0, -1, -1, 0);
    const c0 = buildBundleRec(
      bank,
      getArg0(bank, v0),
      getArg0(bank, v1),
      getArg0(bank, v2),
      getArg0(bank, v3),
      depth + 1,
      anchorIdx
    );
    store<i32>(nodePtr(nodeIdx) + 28, c0);
    return nodeIdx;
  }

  // 6. Isomorphic binary op (with commutative operand reordering!)
  if (isBinaryOp(op0) && op0 == op1 && op1 == op2 && op2 == op3) {
    let l0 = getArg0(bank, v0); let r0 = getArg1(bank, v0);
    let l1 = getArg0(bank, v1); let r1 = getArg1(bank, v1);
    let l2 = getArg0(bank, v2); let r2 = getArg1(bank, v2);
    let l3 = getArg0(bank, v3); let r3 = getArg1(bank, v3);

    if (isCommutative(op0)) {
      // Try all 8 relative swap combinations of lanes 1, 2, 3 against lane 0 (plus swapping lane 0)
      let bestMask: i32 = 0;
      let bestScore: i32 = scoreOperandBundle(bank, l0, l1, l2, l3) + scoreOperandBundle(bank, r0, r1, r2, r3);
      for (let mask: i32 = 1; mask < 8; mask++) {
        const tl1 = (mask & 1) != 0 ? r1 : l1;
        const tr1 = (mask & 1) != 0 ? l1 : r1;
        const tl2 = (mask & 2) != 0 ? r2 : l2;
        const tr2 = (mask & 2) != 0 ? l2 : r2;
        const tl3 = (mask & 4) != 0 ? r3 : l3;
        const tr3 = (mask & 4) != 0 ? l3 : r3;
        const sc = scoreOperandBundle(bank, l0, tl1, tl2, tl3) + scoreOperandBundle(bank, r0, tr1, tr2, tr3);
        if (sc > bestScore) {
          bestScore = sc;
          bestMask = mask;
        }
      }
      if ((bestMask & 1) != 0) { const t = l1; l1 = r1; r1 = t; }
      if ((bestMask & 2) != 0) { const t = l2; l2 = r2; r2 = t; }
      if ((bestMask & 4) != 0) { const t = l3; l3 = r3; r3 = t; }
    }

    const nodeIdx = addTreeNode(v0, v1, v2, v3, TK_VECTOR_OP, op0, ty0, -1, -1, 0);
    const c0 = buildBundleRec(bank, l0, l1, l2, l3, depth + 1, anchorIdx);
    const c1 = buildBundleRec(bank, r0, r1, r2, r3, depth + 1, anchorIdx);
    store<i32>(nodePtr(nodeIdx) + 28, c0);
    store<i32>(nodePtr(nodeIdx) + 32, c1);
    return nodeIdx;
  }

  // 7. Alternating Add/Sub pattern (+,-,+,- or -,+,-,+)
  const altMask = detectAltAddSub(op0, op1, op2, op3);
  if (altMask != 0) {
    const baseOp = (op0 == OP_ADD_I32 || op0 == OP_SUB_I32) ? OP_ADD_I32 : OP_ADD_F32;
    const nodeIdx = addTreeNode(v0, v1, v2, v3, TK_ALT_ADDSUB, baseOp, ty0, -1, -1, altMask);
    const c0 = buildBundleRec(
      bank,
      getArg0(bank, v0),
      getArg0(bank, v1),
      getArg0(bank, v2),
      getArg0(bank, v3),
      depth + 1,
      anchorIdx
    );
    const c1 = buildBundleRec(
      bank,
      getArg1(bank, v0),
      getArg1(bank, v1),
      getArg1(bank, v2),
      getArg1(bank, v3),
      depth + 1,
      anchorIdx
    );
    store<i32>(nodePtr(nodeIdx) + 28, c0);
    store<i32>(nodePtr(nodeIdx) + 32, c1);
    return nodeIdx;
  }

  // Fallback: non-isomorphic -> gather into v128
  return addTreeNode(v0, v1, v2, v3, TK_GATHER, 0, ty0, -1, -1, 0);
}

/**
 * Builds the bottom-up SLP isomorphism tree rooted at a 4-lane consecutive store seed.
 * Also counts external scalar uses for every vectorized node.
 */
export function buildSlpTree(bank: i32, s0: i32, s1: i32, s2: i32, s3: i32): i32 {
  resetTree(bank);
  const storeOp = getOp(bank, s0);
  const valTy = storeOp == OP_STORE_I32 ? 1 : 2;
  const root = addTreeNode(s0, s1, s2, s3, TK_STORE, storeOp, valTy, -1, -1, 0);

  let anchorIdx = s0;
  if (s1 > anchorIdx) anchorIdx = s1;
  if (s2 > anchorIdx) anchorIdx = s2;
  if (s3 > anchorIdx) anchorIdx = s3;

  const c0 = buildBundleRec(
    bank,
    getArg0(bank, s0),
    getArg0(bank, s1),
    getArg0(bank, s2),
    getArg0(bank, s3),
    1,
    anchorIdx
  );
  store<i32>(nodePtr(root) + 28, c0);

  // Tally in-tree uses of each vectorized scalar to determine external extract penalties
  for (let i: i32 = 0; i < treeCount; i++) {
    const k = tKind(i);
    if (k == TK_STORE || k == TK_VECTOR_OP || k == TK_ALT_ADDSUB) {
      for (let lane: i32 = 0; lane < 4; lane++) {
        const sid = tLane(i, lane);
        const a0 = getArg0(bank, sid);
        const a1 = getArg1(bank, sid);
        if (a0 >= 0) store<i32>(TREE_USE_COUNT + (<usize>a0 << 2), load<i32>(TREE_USE_COUNT + (<usize>a0 << 2)) + 1);
        if (a1 >= 0) store<i32>(TREE_USE_COUNT + (<usize>a1 << 2), load<i32>(TREE_USE_COUNT + (<usize>a1 << 2)) + 1);
      }
    }
  }

  for (let i: i32 = 0; i < treeCount; i++) {
    const k = tKind(i);
    if (k == TK_VECTOR_OP || k == TK_ALT_ADDSUB || k == TK_CONSEC_LOAD || k == TK_REVERSE_LOAD) {
      let ext: i32 = 0;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const sid = tLane(i, lane);
        const totalU = load<i32>(USE_COUNT + (<usize>sid << 2));
        const inTreeU = load<i32>(TREE_USE_COUNT + (<usize>sid << 2));
        if (totalU > inTreeU) ext += (totalU - inTreeU);
      }
      store<i32>(nodePtr(i) + 44, ext);
    }
  }

  return root;
}
