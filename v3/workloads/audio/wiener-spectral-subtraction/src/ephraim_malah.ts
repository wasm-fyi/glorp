import {
  N_BINS,
  N_BINS_PAD,
  N_FFT,
  PTR_CUR_MAG2,
  PTR_FFT_IM,
  PTR_FFT_RE,
  PTR_NOISE_PSD,
  PTR_PREV_MAG2,
  PTR_SPEC_MAG,
} from "./fft_mcra";

// Bessel-derived Ephraim-Malah M(v) = exp(-v/2) * ((1+v)*I0(v/2) + v*I1(v/2))
// Precomputed 513-entry table for v in [0, 32] (step dv = 0.0625)
const BESSEL_LUT_LEN: i32 = 513;
const BESSEL_V_MAX: f32 = 32.0;
const PTR_BESSEL_M: usize = memory.data(513 * 4);
const PTR_GAIN: usize = memory.data(132 * 4);

let bessel_ready: bool = false;

// High-accuracy power-series / asymptotic modified Bessel I0(x) and I1(x)
function besselI0(x: f64): f64 {
  const ax: f64 = Math.abs(x);
  if (ax < 3.75) {
    const y: f64 = (x / 3.75) * (x / 3.75);
    return (
      1.0 +
      y * (3.5156229 + y * (3.0899424 + y * (1.2067492 + y * (0.2659732 + y * (0.0360768 + y * 0.0045813)))))
    );
  }
  const y: f64 = 3.75 / ax;
  return (
    (Math.exp(ax) / Math.sqrt(ax)) *
    (0.39894228 +
      y * (0.01328592 + y * (0.00225319 + y * (-0.00157565 + y * (0.00916281 + y * (-0.02057706 + y * (0.02635537 + y * (-0.01647633 + y * 0.00392377))))))))
  );
}

function besselI1(x: f64): f64 {
  const ax: f64 = Math.abs(x);
  let ans: f64;
  if (ax < 3.75) {
    const y: f64 = (x / 3.75) * (x / 3.75);
    ans =
      ax *
      (0.5 +
        y * (0.87890594 + y * (0.51498869 + y * (0.15084934 + y * (0.02658733 + y * (0.00301532 + y * 0.00032411))))));
  } else {
    const y: f64 = 3.75 / ax;
    ans =
      (Math.exp(ax) / Math.sqrt(ax)) *
      (0.39894228 +
        y * (-0.03988024 + y * (-0.00362018 + y * (0.00163801 + y * (-0.01031555 + y * (0.02282967 + y * (-0.02895312 + y * (0.01787654 - y * 0.00420059)))))))) ;
  }
  return x < 0.0 ? -ans : ans;
}

export function initBesselTable(): void {
  if (bessel_ready) return;
  const sqrtPiHalf: f64 = 0.8862269254527580; // sqrt(pi) / 2
  const dv: f64 = <f64>BESSEL_V_MAX / <f64>(BESSEL_LUT_LEN - 1);
  for (let i: i32 = 0; i < BESSEL_LUT_LEN; i++) {
    const v: f64 = <f64>i * dv;
    const halfV: f64 = 0.5 * v;
    const m: f64 =
      sqrtPiHalf *
      Math.exp(-halfV) *
      ((1.0 + v) * besselI0(halfV) + v * besselI1(halfV));
    store<f32>(PTR_BESSEL_M + (<usize>i << 2), <f32>m);
  }
  bessel_ready = true;
}

@inline
function lookupEphraimMalahM(v: f32): f32 {
  if (v <= 0.0) return 0.8862269;
  if (v >= BESSEL_V_MAX) {
    // Asymptotic M(v) ~ sqrt(v) for large v
    return Mathf.sqrt(v);
  }
  const scaled: f32 = v * 16.0; // 1 / 0.0625
  const idx: i32 = <i32>scaled;
  const frac: f32 = scaled - <f32>idx;
  const m0: f32 = load<f32>(PTR_BESSEL_M + (<usize>idx << 2));
  const m1: f32 = load<f32>(PTR_BESSEL_M + (<usize>(idx + 1) << 2));
  return m0 + frac * (m1 - m0);
}

export function computeAndApplyEphraimMalahGain(alphaDD: f32, gainFloor: f32): void {
  const oneMinusAlpha: f32 = 1.0 - alphaDD;
  const vMinFloor = f32x4.splat(gainFloor);
  const vMaxCap = f32x4.splat(1.0);

  for (let k: i32 = 0; k < N_BINS; k++) {
    const off: usize = <usize>k << 2;
    const y2: f32 = load<f32>(PTR_CUR_MAG2 + off);
    const noise: f32 = load<f32>(PTR_NOISE_PSD + off) + 1e-9;
    const gamma: f32 = y2 / noise;
    const prevX2: f32 = load<f32>(PTR_PREV_MAG2 + off);

    const postExcess: f32 = gamma > 1.0 ? gamma - 1.0 : 0.0;
    let xi: f32 = alphaDD * (prevX2 / noise) + oneMinusAlpha * postExcess;
    if (xi < 1e-4) xi = 1e-4;

    const v: f32 = (xi / (1.0 + xi)) * gamma;
    let gain: f32;
    if (gamma > 1e-6) {
      gain = (Mathf.sqrt(v) / gamma) * lookupEphraimMalahM(v);
    } else {
      gain = xi / (1.0 + xi);
    }
    store<f32>(PTR_GAIN + off, gain);
  }

  // Clamp gains to [gainFloor, 1.0] via relaxed_min / relaxed_max and apply to spectrum
  for (let k: i32 = 0; k < N_BINS_PAD; k += 4) {
    const off: usize = <usize>k << 2;
    let vg = v128.load(PTR_GAIN + off);
    vg = f32x4.relaxed_max(vg, vMinFloor);
    vg = f32x4.relaxed_min(vg, vMaxCap);
    v128.store(PTR_GAIN + off, vg);

    const vre = v128.load(PTR_FFT_RE + off);
    const vim = v128.load(PTR_FFT_IM + off);
    v128.store(PTR_FFT_RE + off, f32x4.mul(vre, vg));
    v128.store(PTR_FFT_IM + off, f32x4.mul(vim, vg));

    // Update estimated clean amplitude^2 for next frame's decision-directed SNR
    const vMag = v128.load(PTR_SPEC_MAG + off);
    const vEst = f32x4.mul(vg, vMag);
    v128.store(PTR_PREV_MAG2 + off, f32x4.mul(vEst, vEst));
  }

  // Enforce Hermitian conjugate symmetry on bins [129..255] for real IFFT
  for (let k: i32 = 1; k < N_FFT / 2; k++) {
    const srcOff: usize = <usize>k << 2;
    const dstOff: usize = <usize>(N_FFT - k) << 2;
    store<f32>(PTR_FFT_RE + dstOff, load<f32>(PTR_FFT_RE + srcOff));
    store<f32>(PTR_FFT_IM + dstOff, -load<f32>(PTR_FFT_IM + srcOff));
  }
}
