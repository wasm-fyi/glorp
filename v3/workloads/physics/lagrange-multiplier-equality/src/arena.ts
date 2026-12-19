// Static aligned memory arena for sparse block-banded LDL^T joint solver
export const MAX_BODIES: i32 = 64;
export const MAX_JOINTS: i32 = 96;
export const MAX_ROWS: i32 = 192;
export const MAX_BAND_ENTRIES: i32 = 16384;

// Per-body state: 32 f64s = 256 bytes per body
//  0..2: pos (x,y,z)
//  3..6: quat (x,y,z,w)
//  7..9: vel (vx,vy,vz)
// 10..12: omega (wx,wy,wz)
// 13: invMass
// 14..16: invI_local diag (ix,iy,iz)
// 17..25: invI_world 3x3 row-major
// 26..28: force (fx,fy,fz)
// 29..31: torque (tx,ty,tz)
export const BODY_STRIDE_F64: i32 = 32;
export const BODY_PTR: usize = memory.data(MAX_BODIES * BODY_STRIDE_F64 * 8);

// Joint definitions (64 bytes each = 8 f64/i32 fields):
// i32s at +0: bodyA, +4: bodyB, +8: type (0=dist, 1=ball3, 2=hinge5), +12: rowStart, +16: rowCount
// f64s at +24..40: localA (x,y,z), +48..64: localB (x,y,z), +72..88: axisA (x,y,z), +96..112: axisB (x,y,z), +120: targetDist
export const JOINT_STRIDE_BYTES: i32 = 128;
export const JOINT_PTR: usize = memory.data(MAX_JOINTS * JOINT_STRIDE_BYTES);

// Sparse constraint rows (2 bodies x 6 DOF = 12 f64 Jacobian entries per row + metadata)
// J_VALS: MAX_ROWS * 12 * 8 bytes (linA[3], angA[3], linB[3], angB[3])
export const J_VALS_PTR: usize = memory.data(MAX_ROWS * 12 * 8);
export const J_BODY_A_PTR: usize = memory.data(MAX_ROWS * 4);
export const J_BODY_B_PTR: usize = memory.data(MAX_ROWS * 4);
export const ROW_PERM_PTR: usize = memory.data(MAX_ROWS * 4);
export const ROW_INV_PERM_PTR: usize = memory.data(MAX_ROWS * 4);
export const PHI_ERR_PTR: usize = memory.data(MAX_ROWS * 8);
export const RHS_PTR: usize = memory.data(MAX_ROWS * 8);
export const LAMBDA_PTR: usize = memory.data(MAX_ROWS * 8);

// Skyline sparse banded LDL^T storage for A = J * M^-1 * J^T + eps * I
export const COL_TOP_PTR: usize = memory.data(MAX_ROWS * 4);
export const COL_OFF_PTR: usize = memory.data(MAX_ROWS * 4);
export const DIAG_PTR: usize = memory.data(MAX_ROWS * 8);
export const BAND_PTR: usize = memory.data(MAX_BAND_ENTRIES * 8);

// Temporary work vectors (6 * MAX_BODIES f64s for M^-1 * J^T * lambda)
export const WORK_DV_PTR: usize = memory.data(MAX_BODIES * 6 * 8);
export const BFS_QUEUE_PTR: usize = memory.data(MAX_ROWS * 4);
export const BFS_VISITED_PTR: usize = memory.data(MAX_ROWS * 4);
export const ADJ_DEG_PTR: usize = memory.data(MAX_ROWS * 4);
export const ADJ_LIST_PTR: usize = memory.data(MAX_ROWS * 32 * 4);

@external("env", "pivot_guard_hinted")
export declare function pivotGuardHinted(d: f64, eps: f64): f64;

@external("env", "tail_forward_solve")
export declare function tailForwardSolve(
  colTopPtr: usize,
  colOffPtr: usize,
  bandPtr: usize,
  rhsPtr: usize,
  n: i32
): i32;

@inline
export function bodyF64(b: i32, slot: i32): f64 {
  return load<f64>(BODY_PTR + <usize>(((b * BODY_STRIDE_F64 + slot) << 3)));
}

@inline
export function setBodyF64(b: i32, slot: i32, v: f64): void {
  store<f64>(BODY_PTR + <usize>(((b * BODY_STRIDE_F64 + slot) << 3)), v);
}

/**
 * Vectorized dot product of two 6-DOF blocks (lin3 + ang3) using Wasm 3.0 `f64x2.relaxed_madd`.
 */
@inline
export function simdDot6(ptrA: usize, ptrB: usize): f64 {
  let acc = f64x2.mul(v128.load(ptrA), v128.load(ptrB));
  acc = f64x2.relaxed_madd(v128.load(ptrA + 16), v128.load(ptrB + 16), acc);
  acc = f64x2.relaxed_madd(v128.load(ptrA + 32), v128.load(ptrB + 32), acc);
  return f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
}

/**
 * Vectorized skyline inner product sum_{t=kStart..kEnd-1} A[t] * B[t] via `f64x2.relaxed_madd`.
 */
export function simdDotRange(ptrA: usize, ptrB: usize, count: i32): f64 {
  let acc = f64x2.splat(0.0);
  let i: i32 = 0;
  const limit = count & ~1;
  while (i < limit) {
    const off = <usize>(i << 3);
    acc = f64x2.relaxed_madd(v128.load(ptrA + off), v128.load(ptrB + off), acc);
    i += 2;
  }
  let sum = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
  if (i < count) {
    const off = <usize>(i << 3);
    sum += load<f64>(ptrA + off) * load<f64>(ptrB + off);
  }
  return sum;
}
