export const PI_D: f64 = 3.14159265358979323846;
export const TWO_PI_D: f64 = 6.28318530717958647692;

@inline
export function fabsD(x: f64): f64 {
  return x < 0.0 ? -x : x;
}

@inline
export function cosD(xIn: f64): f64 {
  let x = xIn;
  while (x > PI_D) x -= TWO_PI_D;
  while (x < -PI_D) x += TWO_PI_D;
  let sign: f64 = 1.0;
  if (x > PI_D * 0.5) {
    x = PI_D - x;
    sign = -1.0;
  } else if (x < -PI_D * 0.5) {
    x = -PI_D - x;
    sign = -1.0;
  }
  const x2 = x * x;
  return sign * (1.0 + x2 * (-0.5 + x2 * (0.041666666666666664 + x2 * (-0.001388888888888889 + x2 * (0.0000248015873015873 - x2 * 0.00000027557319223986)))));
}

@inline
export function sinD(xIn: f64): f64 {
  return cosD(xIn - PI_D * 0.5);
}

export const PHASES: i32 = 64;
export const TAPS: i32 = 6;

// Horizontal & vertical 6-tap polyphase Lanczos-3 tables (f32 + Q14 i16)
export const H_BANK_F32: usize = memory.data(PHASES * TAPS * 4);
export const V_BANK_F32: usize = memory.data(PHASES * TAPS * 4);
export const H_BANK_Q14: usize = memory.data(PHASES * TAPS * 2);

@inline
function lanczos3Kernel(x: f64, cutoffScale: f64): f64 {
  const ax = fabsD(x);
  if (ax < 1e-9) return cutoffScale;
  const xs = x * cutoffScale;
  if (fabsD(xs) >= 3.0) return 0.0;
  const pix = PI_D * xs;
  const sinc1 = sinD(pix) / pix;
  const pix3 = pix / 3.0;
  const sinc2 = sinD(pix3) / pix3;
  return cutoffScale * sinc1 * sinc2;
}

export function buildLanczos3Bank(bankF32: usize, bankQ14: usize, cutoffScale: f64): void {
  for (let p: i32 = 0; p < PHASES; p++) {
    const frac = <f64>p / <f64>PHASES;
    const rowF = bankF32 + <usize>(p * TAPS * 4);
    let sum: f64 = 0.0;

    // 6 taps covering relative sample offsets [-2, -1, 0, +1, +2, +3] around floor(pos)
    for (let k: i32 = 0; k < TAPS; k++) {
      const dist = <f64>(k - 2) - frac;
      const w = lanczos3Kernel(dist, cutoffScale);
      store<f32>(rowF + <usize>(k * 4), <f32>w);
      sum += w;
    }

    const invSum = 1.0 / sum;
    for (let k: i32 = 0; k < TAPS; k++) {
      const ptrF = rowF + <usize>(k * 4);
      const wn = <f64>load<f32>(ptrF) * invSum;
      store<f32>(ptrF, <f32>wn);
      if (bankQ14 != 0) {
        const q = <i32>(wn * 16384.0);
        store<i16>(bankQ14 + <usize>((p * TAPS + k) * 2), <i16>q);
      }
    }
  }
}
