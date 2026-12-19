// SIMD128 Chebyshev upper-bound occlusion probability evaluation and light-bleeding reduction.

import {
  M1_PTR,
  M2_PTR,
  RECEIVER_Z_PTR,
  SHADED_RGBA_PTR,
  SHADOW_VIS_PTR,
  SM_RES,
  SM_TEXELS,
} from "./shadow_render";

export function buildReceiverSurface(tiltX: f32, tiltY: f32): void {
  for (let y: i32 = 0; y < SM_RES; y++) {
    const ny = (<f32>y / <f32>SM_RES) - 0.5;
    const rowOff: usize = <usize>y * <usize>SM_RES;
    for (let x: i32 = 0; x < SM_RES; x++) {
      const nx = (<f32>x / <f32>SM_RES) - 0.5;
      // Undulating ground plane + stepped pedestal at center
      let z: f32 = 0.78 + nx * tiltX + ny * tiltY + 0.03 * Mathf.sin(nx * 14.0) * Mathf.cos(ny * 14.0);
      if (x >= 96 && x <= 160 && y >= 96 && y <= 160) {
        z -= 0.14;
      }
      store<f32>(RECEIVER_Z_PTR + (rowOff + <usize>x) * 4, z);
    }
  }
}

// Evaluate Chebyshev one-tailed bound P(z >= t) <= sigma^2 / (sigma^2 + (t - mu)^2) in 4-wide SIMD128.
export function evaluateChebyshevShadows(minVariance: f32, bleedThreshold: f32): void {
  const minVarV = f32x4.splat(minVariance);
  const oneV = f32x4.splat(1.0);
  const zeroV = f32x4.splat(0.0);
  const bleedMinV = f32x4.splat(bleedThreshold);
  const invBleedSpanV = f32x4.splat(1.0 / (1.0 - bleedThreshold));
  const scale255 = f32x4.splat(255.0);
  const ambientR = f32x4.splat(38.0);
  const ambientG = f32x4.splat(44.0);
  const ambientB = f32x4.splat(60.0);
  const sunR = f32x4.splat(212.0);
  const sunG = f32x4.splat(202.0);
  const sunB = f32x4.splat(180.0);
  const alphaMask = i32x4.splat(<i32>0xff000000);

  const totalBytes: usize = <usize>SM_TEXELS * 4;
  for (let off: usize = 0; off < totalBytes; off += 16) {
    const mu = v128.load(M1_PTR + off);
    const m2 = v128.load(M2_PTR + off);
    const t = v128.load(RECEIVER_Z_PTR + off);

    // sigma^2 = max(E[z^2] - E[z]^2, minVariance)
    const variance = f32x4.max(f32x4.sub(m2, f32x4.mul(mu, mu)), minVarV);
    const d = f32x4.sub(t, mu);
    const pMax = f32x4.div(variance, f32x4.add(variance, f32x4.mul(d, d)));

    // Unoccluded if t <= mu (receiver in front of or equal to mean blocker depth)
    const litMask = f32x4.le(t, mu);
    const rawVis = v128.bitselect(oneV, pMax, litMask);

    // Light-bleeding reduction: linstep(bleedThreshold, 1.0, rawVis)
    const vis = f32x4.min(
      f32x4.max(f32x4.mul(f32x4.sub(rawVis, bleedMinV), invBleedSpanV), zeroV),
      oneV
    );
    v128.store(SHADOW_VIS_PTR + off, vis);

    // Shade receiver RGBA8 using trunc_sat_f32x4_u
    const rf = f32x4.min(f32x4.add(ambientR, f32x4.mul(sunR, vis)), scale255);
    const gf = f32x4.min(f32x4.add(ambientG, f32x4.mul(sunG, vis)), scale255);
    const bf = f32x4.min(f32x4.add(ambientB, f32x4.mul(sunB, vis)), scale255);

    const ri = i32x4.trunc_sat_f32x4_u(rf);
    const gi = i32x4.shl(i32x4.trunc_sat_f32x4_u(gf), 8);
    const bi = i32x4.shl(i32x4.trunc_sat_f32x4_u(bf), 16);
    v128.store(SHADED_RGBA_PTR + off, v128.or(alphaMask, v128.or(ri, v128.or(gi, bi))));
  }
}
