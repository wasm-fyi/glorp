import { IMG_W, IMG_H, PLANE_PIXELS } from "./synth_image";

// Precomputed 256-entry conduction coefficient LUT for PM1 exp(-(d/K)^2)
export const COND_LUT_SIZE: i32 = 256;
export const g_condLut = new StaticArray<f32>(COND_LUT_SIZE);

export function buildConductionLut(kappa: f32, mode: i32): void {
  const invK2: f32 = 1.0 / (kappa * kappa);
  // LUT covers |grad|^2 from 0 to 4 * K^2
  const maxD2: f32 = 4.0 * kappa * kappa;
  const step: f32 = maxD2 / <f32>(COND_LUT_SIZE - 1);
  for (let i: i32 = 0; i < COND_LUT_SIZE; i++) {
    const d2: f32 = <f32>i * step;
    if (mode == 0) {
      // PM2 Lorentzian: 1 / (1 + d^2 / K^2)
      unchecked((g_condLut[i] = 1.0 / (1.0 + d2 * invK2)));
    } else {
      // PM1 Exponential: exp(-d^2 / K^2)
      unchecked((g_condLut[i] = Mathf.exp(-d2 * invK2)));
    }
  }
}

@inline
function condSimdPM2(diff: v128, vInvK2: v128, vOne: v128): v128 {
  const d2 = f32x4.mul(diff, diff);
  return f32x4.div(vOne, f32x4.add(vOne, f32x4.mul(d2, vInvK2)));
}

@inline
function condSimdPM1Approx(diff: v128, vInvK2: v128, vOne: v128): v128 {
  // Fast rational-Padé approximation of exp(-x) for x >= 0:
  // 1 / (1 + x + 0.5*x^2 + 0.1666667*x^3)
  const x = f32x4.mul(f32x4.mul(diff, diff), vInvK2);
  const x2 = f32x4.mul(x, x);
  const x3 = f32x4.mul(x2, x);
  const denom = f32x4.add(
    f32x4.add(vOne, x),
    f32x4.add(
      f32x4.mul(x2, f32x4.splat(0.5)),
      f32x4.mul(x3, f32x4.splat(0.16666667))
    )
  );
  return f32x4.div(vOne, denom);
}

// One 8-neighbor Perona-Malik PDE step over a Float32 plane using SIMD128 (4 pixels/iter)
export function diffusePlaneStepSimd(
  src: StaticArray<f32>,
  dst: StaticArray<f32>,
  kappa: f32,
  dt: f32,
  mode: i32
): void {
  const srcPtr = changetype<usize>(src);
  const dstPtr = changetype<usize>(dst);

  // Copy boundary rows directly using bulk-memory
  memory.copy(dstPtr, srcPtr, <usize>IMG_W * 4);
  memory.copy(
    dstPtr + <usize>((IMG_H - 1) * IMG_W * 4),
    srcPtr + <usize>((IMG_H - 1) * IMG_W * 4),
    <usize>IMG_W * 4
  );

  const vOne = f32x4.splat(1.0);
  const vInvK2 = f32x4.splat(1.0 / (kappa * kappa));
  const vDiagW = f32x4.splat(0.5);
  const vDt = f32x4.splat(dt);
  const vZero = f32x4.splat(0.0);
  const vMax = f32x4.splat(255.0);

  for (let y: i32 = 1; y < IMG_H - 1; y++) {
    const rowOff = <usize>(y * IMG_W * 4);
    const prevOff = <usize>((y - 1) * IMG_W * 4);
    const nextOff = <usize>((y + 1) * IMG_W * 4);

    // Left border pixel
    unchecked((dst[y * IMG_W] = src[y * IMG_W]));

    // Interior SIMD128 loop: x = 1 .. IMG_W - 5 in steps of 4
    let x: i32 = 1;
    for (; x + 4 <= IMG_W - 1; x += 4) {
      const pOff = <usize>(x * 4);
      const vc = v128.load(srcPtr + rowOff + pOff);

      // 4 cardinal neighbors
      const vn = v128.load(srcPtr + prevOff + pOff);
      const vs = v128.load(srcPtr + nextOff + pOff);
      const vw = v128.load(srcPtr + rowOff + pOff - 4);
      const ve = v128.load(srcPtr + rowOff + pOff + 4);

      // 4 diagonal neighbors
      const vnw = v128.load(srcPtr + prevOff + pOff - 4);
      const vne = v128.load(srcPtr + prevOff + pOff + 4);
      const vsw = v128.load(srcPtr + nextOff + pOff - 4);
      const vse = v128.load(srcPtr + nextOff + pOff + 4);

      const dN = f32x4.sub(vn, vc);
      const dS = f32x4.sub(vs, vc);
      const dW = f32x4.sub(vw, vc);
      const dE = f32x4.sub(ve, vc);

      const dNW = f32x4.sub(vnw, vc);
      const dNE = f32x4.sub(vne, vc);
      const dSW = f32x4.sub(vsw, vc);
      const dSE = f32x4.sub(vse, vc);

      let gN: v128, gS: v128, gW: v128, gE: v128;
      let gNW: v128, gNE: v128, gSW: v128, gSE: v128;

      if (mode == 0) {
        gN = condSimdPM2(dN, vInvK2, vOne);
        gS = condSimdPM2(dS, vInvK2, vOne);
        gW = condSimdPM2(dW, vInvK2, vOne);
        gE = condSimdPM2(dE, vInvK2, vOne);
        gNW = condSimdPM2(dNW, vInvK2, vOne);
        gNE = condSimdPM2(dNE, vInvK2, vOne);
        gSW = condSimdPM2(dSW, vInvK2, vOne);
        gSE = condSimdPM2(dSE, vInvK2, vOne);
      } else {
        gN = condSimdPM1Approx(dN, vInvK2, vOne);
        gS = condSimdPM1Approx(dS, vInvK2, vOne);
        gW = condSimdPM1Approx(dW, vInvK2, vOne);
        gE = condSimdPM1Approx(dE, vInvK2, vOne);
        gNW = condSimdPM1Approx(dNW, vInvK2, vOne);
        gNE = condSimdPM1Approx(dNE, vInvK2, vOne);
        gSW = condSimdPM1Approx(dSW, vInvK2, vOne);
        gSE = condSimdPM1Approx(dSE, vInvK2, vOne);
      }

      const cardFlux = f32x4.add(
        f32x4.add(f32x4.mul(gN, dN), f32x4.mul(gS, dS)),
        f32x4.add(f32x4.mul(gW, dW), f32x4.mul(gE, dE))
      );
      const diagFlux = f32x4.mul(
        vDiagW,
        f32x4.add(
          f32x4.add(f32x4.mul(gNW, dNW), f32x4.mul(gNE, dNE)),
          f32x4.add(f32x4.mul(gSW, dSW), f32x4.mul(gSE, dSE))
        )
      );

      let updated = f32x4.add(vc, f32x4.mul(vDt, f32x4.add(cardFlux, diagFlux)));
      updated = f32x4.min(vMax, f32x4.max(vZero, updated));
      v128.store(dstPtr + rowOff + pOff, updated);
    }

    // Scalar tail using LUT for remaining interior pixels
    const lutScale: f32 = <f32>(COND_LUT_SIZE - 1) / (4.0 * kappa * kappa);
    for (; x < IMG_W - 1; x++) {
      const idx = y * IMG_W + x;
      const c = unchecked(src[idx]);
      let flux: f32 = 0.0;
      for (let dy: i32 = -1; dy <= 1; dy++) {
        for (let dx: i32 = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          const n = unchecked(src[(y + dy) * IMG_W + (x + dx)]);
          const d = n - c;
          let lutIdx = <i32>(d * d * lutScale);
          if (lutIdx >= COND_LUT_SIZE) lutIdx = COND_LUT_SIZE - 1;
          const g = unchecked(g_condLut[lutIdx]);
          const w: f32 = (dx != 0 && dy != 0) ? 0.5 : 1.0;
          flux += w * g * d;
        }
      }
      let outVal = c + dt * flux;
      if (outVal < 0.0) outVal = 0.0;
      if (outVal > 255.0) outVal = 255.0;
      unchecked((dst[idx] = outVal));
    }

    // Right border pixel
    unchecked((dst[y * IMG_W + IMG_W - 1] = src[y * IMG_W + IMG_W - 1]));
  }
}

// Quantize & digest Float32 plane using SIMD128 trunc_sat_f32x4_s
export function quantizeAndDigestPlaneSimd(plane: StaticArray<f32>, outU8: StaticArray<u8>): u64 {
  const srcPtr = changetype<usize>(plane);
  const dstPtr = changetype<usize>(outU8);
  let h: u64 = 0xCBF29CE484222325;

  for (let i: i32 = 0; i < PLANE_PIXELS; i += 4) {
    const vf = v128.load(srcPtr + <usize>(i * 4));
    const vi = i32x4.trunc_sat_f32x4_s(f32x4.add(vf, f32x4.splat(0.5)));
    const q0 = <u8>i32x4.extract_lane(vi, 0);
    const q1 = <u8>i32x4.extract_lane(vi, 1);
    const q2 = <u8>i32x4.extract_lane(vi, 2);
    const q3 = <u8>i32x4.extract_lane(vi, 3);
    store<u8>(dstPtr + <usize>i, q0);
    store<u8>(dstPtr + <usize>(i + 1), q1);
    store<u8>(dstPtr + <usize>(i + 2), q2);
    store<u8>(dstPtr + <usize>(i + 3), q3);
    const packed: u64 =
      (<u64>q0) | (<u64>q1 << 8) | (<u64>q2 << 16) | (<u64>q3 << 24);
    h ^= packed;
    h *= 1099511628211;
  }
  return h;
}
