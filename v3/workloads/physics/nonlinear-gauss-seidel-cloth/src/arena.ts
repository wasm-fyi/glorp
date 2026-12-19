// Static aligned arena for 32x32 cloth vertex-spring CSR graph & Chebyshev iterates
export const GRID_W: i32 = 32;
export const GRID_H: i32 = 32;
export const NUM_VERTS: i32 = GRID_W * GRID_H; // 1024
export const MAX_ADJ: i32 = 12288; // directed neighbor incidences (structural + shear + bending)

// 16-byte aligned vec4 slots (x, y, z, pad) per vertex -> 1024 * 16 = 16384 bytes
export const POS_CURR_PTR: usize = memory.data(NUM_VERTS * 16);
export const POS_PREV_PTR: usize = memory.data(NUM_VERTS * 16);
export const POS_NEXT_PTR: usize = memory.data(NUM_VERTS * 16);
export const POS_TILDE_PTR: usize = memory.data(NUM_VERTS * 16);
export const POS_OLD_PTR: usize = memory.data(NUM_VERTS * 16);
export const VEL_PTR: usize = memory.data(NUM_VERTS * 16);
export const MASS_PTR: usize = memory.data(NUM_VERTS * 4);
export const PINNED_PTR: usize = memory.data(NUM_VERTS * 4);

// CSR vertex-spring graph: for each vertex i, adj[head[i] .. head[i+1]] gives neighbor j, rest L, stiffness k
export const ADJ_HEAD_PTR: usize = memory.data((NUM_VERTS + 1) * 4);
export const ADJ_NBR_PTR: usize = memory.data(MAX_ADJ * 4);
export const ADJ_REST_PTR: usize = memory.data(MAX_ADJ * 4);
export const ADJ_STIFF_PTR: usize = memory.data(MAX_ADJ * 4);

@external("env", "cheb_state_init")
export declare function chebStateInit(rho: f32): void;

@external("env", "cheb_next_omega")
export declare function chebNextOmega(iter: i32, residual: f32): f32;

@external("env", "cheb_restarts")
export declare function chebRestarts(): i32;

@inline
export function loadV(base: usize, idx: i32): v128 {
  return v128.load(base + <usize>(idx << 4));
}

@inline
export function storeV(base: usize, idx: i32, v: v128): void {
  v128.store(base + <usize>(idx << 4), v);
}

/**
 * Chebyshev three-term extrapolation using Wasm 3.0 `f32x4.relaxed_madd`:
 *   x_next[i] = x_prev[i] + omega * (gamma * (x_gs - x_curr) + x_curr - x_prev)
 */
export function chebyshevExtrapolateAll(omega: f32, gamma: f32): f32 {
  const vOmega = f32x4.splat(omega);
  const vGamma = f32x4.splat(gamma);
  let maxDeltaSq: f32 = 0.0;

  for (let i: i32 = 0; i < NUM_VERTS; i++) {
    if (load<i32>(PINNED_PTR + <usize>(i << 2)) != 0) {
      const p = loadV(POS_CURR_PTR, i);
      storeV(POS_NEXT_PTR, i, p);
      continue;
    }
    const xPrev = loadV(POS_PREV_PTR, i);
    const xCurr = loadV(POS_CURR_PTR, i);
    const xGs = loadV(POS_NEXT_PTR, i);

    const diffGs = f32x4.sub(xGs, xCurr);
    const inner = f32x4.relaxed_madd(vGamma, diffGs, f32x4.sub(xCurr, xPrev));
    const xNext = f32x4.relaxed_madd(vOmega, inner, xPrev);
    storeV(POS_NEXT_PTR, i, xNext);

    const stepDiff = f32x4.sub(xNext, xCurr);
    const sq = f32x4.mul(stepDiff, stepDiff);
    const d2 =
      f32x4.extract_lane(sq, 0) +
      f32x4.extract_lane(sq, 1) +
      f32x4.extract_lane(sq, 2);
    if (d2 > maxDeltaSq) maxDeltaSq = d2;
  }

  return Mathf.sqrt(maxDeltaSq);
}
