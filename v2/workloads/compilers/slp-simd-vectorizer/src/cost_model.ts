// SIMD128-accelerated vector-packing cost model for SLP trees.
// Computes scalar cost, vector cost, shuffle/gather/extract overhead, and profitability.

import {
  OP_ABS_F32,
  OP_DIV_F32,
  OP_FTOI_SAT,
  OP_ITOF,
  OP_MUL_F32,
  OP_MUL_I32,
  OP_NEG_F32,
  OP_SHL_I32,
  OP_SHR_I32,
} from "./ir";
import {
  TK_ALT_ADDSUB,
  TK_CONSEC_LOAD,
  TK_CONST_VEC,
  TK_GATHER,
  TK_REVERSE_LOAD,
  TK_SPLAT,
  TK_STORE,
  TK_VECTOR_OP,
  tExtUses,
  tKind,
  tOp,
  treeCount,
} from "./slp_tree";

function scalarOpCost(op: i32): i32 {
  if (op == OP_DIV_F32) return 10;
  if (op == OP_MUL_I32 || op == OP_MUL_F32) return 4;
  if (op == OP_ITOF || op == OP_FTOI_SAT) return 3;
  if (op == OP_ABS_F32 || op == OP_NEG_F32) return 2;
  if (op == OP_SHL_I32 || op == OP_SHR_I32) return 2;
  return 2;
}

function vectorOpCost(op: i32): i32 {
  if (op == OP_DIV_F32) return 14;
  if (op == OP_MUL_I32 || op == OP_MUL_F32) return 5;
  if (op == OP_ITOF || op == OP_FTOI_SAT) return 4;
  if (op == OP_ABS_F32 || op == OP_NEG_F32) return 2;
  return 3;
}

export let lastScalarCost: i32 = 0;
export let lastVectorCost: i32 = 0;
export let lastOverheadCost: i32 = 0;
export let lastVectorizedNodes: i32 = 0;

/**
 * Evaluates the profitability of the current SLP tree using i32x4 SIMD128 accumulation
 * across lanes: [scalarCost, vectorCost, overheadCost, vectorizedNodeCount].
 * Returns net savings (scalarCost - (vectorCost + overheadCost)). Positive => profitable!
 */
export function evaluateTreeCost(): i32 {
  let acc: v128 = i32x4.splat(0);

  for (let i: i32 = 0; i < treeCount; i++) {
    const k = tKind(i);
    const op = tOp(i);
    const ext = tExtUses(i);

    let sc: i32 = 0;
    let vc: i32 = 0;
    let ov: i32 = ext * 2; // each external scalar use requires a lane extract
    let vn: i32 = 0;

    if (k == TK_STORE) {
      sc = 4 * 3;
      vc = 4;
      vn = 1;
    } else if (k == TK_CONSEC_LOAD) {
      sc = 4 * 3;
      vc = 4;
      vn = 1;
    } else if (k == TK_REVERSE_LOAD) {
      sc = 4 * 3;
      vc = 4;
      ov += 2; // i32x4.shuffle reverse penalty
      vn = 1;
    } else if (k == TK_VECTOR_OP) {
      sc = 4 * scalarOpCost(op);
      vc = vectorOpCost(op);
      vn = 1;
    } else if (k == TK_ALT_ADDSUB) {
      // 4 scalar add/sub vs 1 vadd + 1 vsub + 1 vshuffle
      sc = 4 * 2;
      vc = 3 + 3;
      ov += 2;
      vn = 1;
    } else if (k == TK_SPLAT) {
      // Uniform splat: scalar already exists, 1 splat op
      sc = 0;
      vc = 2;
    } else if (k == TK_CONST_VEC) {
      sc = 4;
      vc = 2;
      vn = 1;
    } else if (k == TK_GATHER) {
      // Packing 4 independent scalars via replace_lane x4
      sc = 0;
      vc = 0;
      ov += 6;
    }

    const delta: v128 = i32x4(sc, vc, ov, vn);
    acc = i32x4.add(acc, delta);
  }

  lastScalarCost = i32x4.extract_lane(acc, 0);
  lastVectorCost = i32x4.extract_lane(acc, 1);
  lastOverheadCost = i32x4.extract_lane(acc, 2);
  lastVectorizedNodes = i32x4.extract_lane(acc, 3);

  return lastScalarCost - (lastVectorCost + lastOverheadCost);
}
