import {
  ADJ_HEAD_PTR,
  ADJ_NBR_PTR,
  ADJ_REST_PTR,
  ADJ_STIFF_PTR,
  GRID_W,
  MASS_PTR,
  NUM_VERTS,
  PINNED_PTR,
  POS_CURR_PTR,
  POS_NEXT_PTR,
  POS_OLD_PTR,
  POS_PREV_PTR,
  POS_TILDE_PTR,
  VEL_PTR,
  chebNextOmega,
  chebRestarts,
  chebStateInit,
  chebyshevExtrapolateAll,
  loadV,
  storeV,
} from "./arena";

/**
 * Evaluates projective dynamics objective residual energy:
 *   0.5 * sum_i (m_i / dt^2) ||x_i - s_i||^2 + 0.5 * sum_e k_e (||x_i - x_j|| - L_e)^2
 */
export function computeClothEnergy(invDt2: f32): f32 {
  let eInertial: f32 = 0.0;
  let eElastic: f32 = 0.0;

  for (let i: i32 = 0; i < NUM_VERTS; i++) {
    const xi = loadV(POS_CURR_PTR, i);
    const si = loadV(POS_TILDE_PTR, i);
    const dx = f32x4.sub(xi, si);
    const sq = f32x4.mul(dx, dx);
    const d2 =
      f32x4.extract_lane(sq, 0) +
      f32x4.extract_lane(sq, 1) +
      f32x4.extract_lane(sq, 2);
    const m = load<f32>(MASS_PTR + <usize>(i << 2));
    eInertial += 0.5 * m * invDt2 * d2;

    const start = load<i32>(ADJ_HEAD_PTR + <usize>(i << 2));
    const end = load<i32>(ADJ_HEAD_PTR + <usize>((i + 1) << 2));
    for (let e: i32 = start; e < end; e++) {
      const j = load<i32>(ADJ_NBR_PTR + <usize>(e << 2));
      if (j <= i) continue;
      const xj = loadV(POS_CURR_PTR, j);
      const diff = f32x4.sub(xi, xj);
      const l2 = f32x4.mul(diff, diff);
      const dist = Mathf.sqrt(
        f32x4.extract_lane(l2, 0) +
          f32x4.extract_lane(l2, 1) +
          f32x4.extract_lane(l2, 2) +
          1e-12
      );
      const rest = load<f32>(ADJ_REST_PTR + <usize>(e << 2));
      const k = load<f32>(ADJ_STIFF_PTR + <usize>(e << 2));
      const stretch = dist - rest;
      eElastic += 0.5 * k * stretch * stretch;
    }
  }
  return eInertial + eElastic;
}

/**
 * Red-Black Nonlinear Gauss-Seidel local projective sweep.
 * Reads neighbors from POS_NEXT_PTR (updated in-place by red/black order) and writes vertex i into POS_NEXT_PTR.
 */
function nonlinearGaussSeidelSweep(invDt2: f32): f32 {
  let maxStretch: f32 = 0.0;

  for (let color: i32 = 0; color < 2; color++) {
    for (let i: i32 = 0; i < NUM_VERTS; i++) {
      const r = i / GRID_W;
      const c = i - r * GRID_W;
      if (((r + c) & 1) != color) continue;
      if (load<i32>(PINNED_PTR + <usize>(i << 2)) != 0) continue;

      const mInvDt2 = load<f32>(MASS_PTR + <usize>(i << 2)) * invDt2;
      const xi = loadV(POS_NEXT_PTR, i);
      const si = loadV(POS_TILDE_PTR, i);

      let rhs = f32x4.mul(f32x4.splat(mInvDt2), si);
      let diag = mInvDt2;

      const start = load<i32>(ADJ_HEAD_PTR + <usize>(i << 2));
      const end = load<i32>(ADJ_HEAD_PTR + <usize>((i + 1) << 2));
      for (let e: i32 = start; e < end; e++) {
        const j = load<i32>(ADJ_NBR_PTR + <usize>(e << 2));
        const rest = load<f32>(ADJ_REST_PTR + <usize>(e << 2));
        const k = load<f32>(ADJ_STIFF_PTR + <usize>(e << 2));
        const xj = loadV(POS_NEXT_PTR, j);

        const diff = f32x4.sub(xi, xj);
        const sq = f32x4.mul(diff, diff);
        const dist = Mathf.sqrt(
          f32x4.extract_lane(sq, 0) +
            f32x4.extract_lane(sq, 1) +
            f32x4.extract_lane(sq, 2) +
            1e-12
        );
        const target = f32x4.relaxed_madd(f32x4.splat(rest / dist), diff, xj);
        rhs = f32x4.relaxed_madd(f32x4.splat(k), target, rhs);
        diag += k;

        const err = Mathf.abs(dist - rest);
        if (err > maxStretch) maxStretch = err;
      }

      storeV(POS_NEXT_PTR, i, f32x4.div(rhs, f32x4.splat(diag)));
    }
  }
  return maxStretch;
}

/**
 * Runs one timestep of Chebyshev-accelerated Nonlinear Gauss-Seidel projective cloth simulation.
 */
export function stepChebyshevCloth(
  dt: f32,
  time: f32,
  mode: i32,
  iters: i32
): f32 {
  const invDt2: f32 = <f32>1.0 / (dt * dt);

  // 1. Predict inertial target s_i = x_i + dt * v_i + dt^2 * (g + F_wind / m)
  for (let i: i32 = 0; i < NUM_VERTS; i++) {
    const x = loadV(POS_CURR_PTR, i);
    storeV(POS_OLD_PTR, i, x);
    if (load<i32>(PINNED_PTR + <usize>(i << 2)) != 0) {
      storeV(POS_TILDE_PTR, i, x);
      storeV(POS_PREV_PTR, i, x);
      storeV(POS_NEXT_PTR, i, x);
      continue;
    }

    const px = f32x4.extract_lane(x, 0);
    const py = f32x4.extract_lane(x, 1);
    const pz = f32x4.extract_lane(x, 2);

    const windZ: f32 =
      mode == 0
        ? 0.28 * (1.2 + Mathf.sin(time * 2.7 + px * 1.8 + py * 0.9))
        : 0.08 * Mathf.cos(time * 2.1 + px * 1.4);
    const windX: f32 = 0.06 * Mathf.sin(time * 3.1 + pz * 1.6);
    const accel = f32x4(windX, -9.81, windZ, 0.0);

    const v = loadV(VEL_PTR, i);
    const s = f32x4.relaxed_madd(
      f32x4.splat(dt),
      v,
      f32x4.relaxed_madd(f32x4.splat(dt * dt), accel, x)
    );
    storeV(POS_TILDE_PTR, i, s);
    storeV(POS_CURR_PTR, i, s);
    storeV(POS_PREV_PTR, i, s);
    storeV(POS_NEXT_PTR, i, s);
  }

  chebStateInit(0.96);

  // 2. Chebyshev-accelerated Nonlinear Gauss-Seidel iterations
  let lastStretch: f32 = 0.0;
  for (let k: i32 = 0; k < iters; k++) {
    memory.copy(POS_NEXT_PTR, POS_CURR_PTR, <usize>(NUM_VERTS << 4));
    lastStretch = nonlinearGaussSeidelSweep(invDt2);

    const energy = computeClothEnergy(invDt2);
    const omega = chebNextOmega(k, energy);
    const _stepNorm = chebyshevExtrapolateAll(omega, 0.92);

    // Rotate buffers: prev <- curr, curr <- next
    memory.copy(POS_PREV_PTR, POS_CURR_PTR, <usize>(NUM_VERTS << 4));
    memory.copy(POS_CURR_PTR, POS_NEXT_PTR, <usize>(NUM_VERTS << 4));
  }

  // 3. Sphere obstacle collision for tabletop drape (mode == 1) + velocity update
  const invDt: f32 = <f32>1.0 / dt;
  const sphereC = f32x4(0.0, 0.45, 0.0, 0.0);
  const sphereR: f32 = 0.56;

  for (let i: i32 = 0; i < NUM_VERTS; i++) {
    if (load<i32>(PINNED_PTR + <usize>(i << 2)) != 0) continue;
    let x = loadV(POS_CURR_PTR, i);
    if (mode == 1) {
      const diff = f32x4.sub(x, sphereC);
      const sq = f32x4.mul(diff, diff);
      const d = Mathf.sqrt(
        f32x4.extract_lane(sq, 0) +
          f32x4.extract_lane(sq, 1) +
          f32x4.extract_lane(sq, 2) +
          1e-12
      );
      if (d < sphereR) {
        x = f32x4.relaxed_madd(f32x4.splat(sphereR / d), diff, sphereC);
        storeV(POS_CURR_PTR, i, x);
      }
    }
    const oldX = loadV(POS_OLD_PTR, i);
    const vNew = f32x4.mul(f32x4.sub(x, oldX), f32x4.splat(<f32>(invDt * 0.992)));
    storeV(VEL_PTR, i, vNew);
  }

  return lastStretch + 0.0001 * <f32>chebRestarts();
}
