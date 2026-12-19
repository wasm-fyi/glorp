export const N_FFT: i32 = 256;
export const N_BINS: i32 = 129; // N_FFT/2 + 1 (padded to 132 for 4-wide SIMD)
export const N_BINS_PAD: i32 = 132;
export const HOP: i32 = 128;
export const N_SAMPLES: i32 = 8192;

// Static zero-allocation buffers for stub runtime idempotency
const PTR_TW_COS: usize = memory.data(256 * 4);
const PTR_TW_SIN: usize = memory.data(256 * 4);
const PTR_WINDOW: usize = memory.data(256 * 4);
const PTR_BITREV: usize = memory.data(256 * 4);

export const PTR_FFT_RE: usize = memory.data(256 * 4);
export const PTR_FFT_IM: usize = memory.data(256 * 4);

// MCRA noise PSD tracking arrays (size 132 f32s)
export const PTR_NOISE_PSD: usize = memory.data(132 * 4);
export const PTR_SMOOTH_S: usize = memory.data(132 * 4);
export const PTR_SMIN: usize = memory.data(132 * 4);
export const PTR_STMP: usize = memory.data(132 * 4);
export const PTR_SPEECH_P: usize = memory.data(132 * 4);
export const PTR_PREV_MAG2: usize = memory.data(132 * 4);
export const PTR_CUR_MAG2: usize = memory.data(132 * 4);
export const PTR_SPEC_MAG: usize = memory.data(132 * 4);

let tables_ready: bool = false;

export function initFftAndMcraTables(): void {
  if (!tables_ready) {
    const twoPi: f64 = 6.28318530717958647692;
    for (let i: i32 = 0; i < N_FFT; i++) {
      const ang: f64 = twoPi * <f64>i / <f64>N_FFT;
      store<f32>(PTR_TW_COS + (<usize>i << 2), <f32>Math.cos(ang));
      store<f32>(PTR_TW_SIN + (<usize>i << 2), <f32>Math.sin(ang));
      // Root-Hann window for perfect overlap-add reconstruction at 50% overlap
      const h: f64 = 0.5 * (1.0 - Math.cos(twoPi * (<f64>i + 0.5) / <f64>N_FFT));
      store<f32>(PTR_WINDOW + (<usize>i << 2), <f32>Math.sqrt(h));

      // 8-bit bit reversal
      let rev: i32 = 0;
      let v: i32 = i;
      for (let b: i32 = 0; b < 8; b++) {
        rev = (rev << 1) | (v & 1);
        v >>= 1;
      }
      store<i32>(PTR_BITREV + (<usize>i << 2), rev);
    }
    tables_ready = true;
  }
}

export function resetMcraState(initNoiseFloor: f32): void {
  for (let k: i32 = 0; k < N_BINS_PAD; k++) {
    const off: usize = <usize>k << 2;
    store<f32>(PTR_NOISE_PSD + off, initNoiseFloor);
    store<f32>(PTR_SMOOTH_S + off, initNoiseFloor);
    store<f32>(PTR_SMIN + off, initNoiseFloor);
    store<f32>(PTR_STMP + off, initNoiseFloor);
    store<f32>(PTR_SPEECH_P + off, 0.0);
    store<f32>(PTR_PREV_MAG2 + off, initNoiseFloor);
    store<f32>(PTR_CUR_MAG2 + off, 0.0);
    store<f32>(PTR_SPEC_MAG + off, 0.0);
  }
}

export function loadWindowedFrame(signalPtr: usize, offset: i32): void {
  for (let i: i32 = 0; i < N_FFT; i += 4) {
    const off: usize = <usize>i << 2;
    const x = v128.load(signalPtr + (<usize>offset << 2) + off);
    const w = v128.load(PTR_WINDOW + off);
    v128.store(PTR_FFT_RE + off, f32x4.mul(x, w));
    v128.store(PTR_FFT_IM + off, f32x4.splat(0.0));
  }
}

export function fft256(inverse: bool): void {
  // Bit-reverse permutation
  for (let i: i32 = 0; i < N_FFT; i++) {
    const j: i32 = load<i32>(PTR_BITREV + (<usize>i << 2));
    if (i < j) {
      const oi: usize = <usize>i << 2;
      const oj: usize = <usize>j << 2;
      const tr: f32 = load<f32>(PTR_FFT_RE + oi);
      const ti: f32 = load<f32>(PTR_FFT_IM + oi);
      store<f32>(PTR_FFT_RE + oi, load<f32>(PTR_FFT_RE + oj));
      store<f32>(PTR_FFT_IM + oi, load<f32>(PTR_FFT_IM + oj));
      store<f32>(PTR_FFT_RE + oj, tr);
      store<f32>(PTR_FFT_IM + oj, ti);
    }
  }

  const sign: f32 = inverse ? 1.0 : -1.0;
  for (let size: i32 = 2; size <= N_FFT; size <<= 1) {
    const half: i32 = size >> 1;
    const step: i32 = N_FFT / size;
    for (let base: i32 = 0; base < N_FFT; base += size) {
      for (let k: i32 = 0; k < half; k++) {
        const twIdx: usize = <usize>(k * step) << 2;
        const wr: f32 = load<f32>(PTR_TW_COS + twIdx);
        const wi: f32 = sign * load<f32>(PTR_TW_SIN + twIdx);

        const p0: usize = <usize>(base + k) << 2;
        const p1: usize = <usize>(base + k + half) << 2;

        const xr: f32 = load<f32>(PTR_FFT_RE + p1);
        const xi: f32 = load<f32>(PTR_FFT_IM + p1);
        const tr: f32 = wr * xr - wi * xi;
        const ti: f32 = wr * xi + wi * xr;

        const ur: f32 = load<f32>(PTR_FFT_RE + p0);
        const ui: f32 = load<f32>(PTR_FFT_IM + p0);
        store<f32>(PTR_FFT_RE + p0, ur + tr);
        store<f32>(PTR_FFT_IM + p0, ui + ti);
        store<f32>(PTR_FFT_RE + p1, ur - tr);
        store<f32>(PTR_FFT_IM + p1, ui - ti);
      }
    }
  }

  if (inverse) {
    const vInv = f32x4.splat(1.0 / <f32>N_FFT);
    for (let i: i32 = 0; i < N_FFT; i += 4) {
      const off: usize = <usize>i << 2;
      const re = v128.load(PTR_FFT_RE + off);
      const w = v128.load(PTR_WINDOW + off);
      v128.store(PTR_FFT_RE + off, f32x4.mul(f32x4.mul(re, vInv), w));
    }
  }
}

export function updateMcraNoisePsd(frameIdx: i32): void {
  // Compute |Y(k)|^2 across bins 0..128
  for (let k: i32 = 0; k < N_BINS; k++) {
    const off: usize = <usize>k << 2;
    const re: f32 = load<f32>(PTR_FFT_RE + off);
    const im: f32 = load<f32>(PTR_FFT_IM + off);
    const mag2: f32 = re * re + im * im;
    store<f32>(PTR_CUR_MAG2 + off, mag2);
    store<f32>(PTR_SPEC_MAG + off, Mathf.sqrt(mag2 + 1e-12));
  }

  // Frequency smoothing Sf(k) = 0.25*Y[k-1] + 0.5*Y[k] + 0.25*Y[k+1]
  // and temporal smoothing S(k) = 0.7*S(k) + 0.3*Sf(k) using relaxed_madd
  const vAlphaS = f32x4.splat(0.7);
  const vOneMinus = f32x4.splat(0.3);
  const vMinRatio = f32x4.splat(5.0);
  const vOne = f32x4.splat(1.0);
  const vZero = f32x4.splat(0.0);
  const vAlphaP = f32x4.splat(0.2);
  const vOneMinusP = f32x4.splat(0.8);
  const vAlphaD = f32x4.splat(0.85);
  const vEps = f32x4.splat(1e-9);

  // Scalar frequency smoothing pass into PTR_STMP temporarily (safe before Smin update)
  for (let k: i32 = 0; k < N_BINS; k++) {
    const km: i32 = k > 0 ? k - 1 : 0;
    const kp: i32 = k + 1 < N_BINS ? k + 1 : N_BINS - 1;
    const sf: f32 =
      0.25 * load<f32>(PTR_CUR_MAG2 + (<usize>km << 2)) +
      0.50 * load<f32>(PTR_CUR_MAG2 + (<usize>k << 2)) +
      0.25 * load<f32>(PTR_CUR_MAG2 + (<usize>kp << 2));
    const sPrev: f32 = load<f32>(PTR_SMOOTH_S + (<usize>k << 2));
    store<f32>(PTR_SMOOTH_S + (<usize>k << 2), 0.7 * sPrev + 0.3 * sf);
  }

  const resetWin: bool = (frameIdx % 16) == 0;
  for (let k: i32 = 0; k < N_BINS_PAD; k += 4) {
    const off: usize = <usize>k << 2;
    const vS = v128.load(PTR_SMOOTH_S + off);
    const vSminOld = v128.load(PTR_SMIN + off);
    const vStmpOld = v128.load(PTR_STMP + off);

    let vSmin: v128;
    let vStmp: v128;
    if (resetWin) {
      vSmin = f32x4.relaxed_min(vStmpOld, vS);
      vStmp = vS;
    } else {
      vSmin = f32x4.relaxed_min(vSminOld, vS);
      vStmp = f32x4.relaxed_min(vStmpOld, vS);
    }
    v128.store(PTR_SMIN + off, vSmin);
    v128.store(PTR_STMP + off, vStmp);

    // Speech presence indicator I(k) = (S(k) / (Smin(k) + eps) > 5.0) ? 1.0 : 0.0
    const vRatio = f32x4.div(vS, f32x4.add(vSmin, vEps));
    const vMask = f32x4.gt(vRatio, vMinRatio);
    const vInd = i32x4.relaxed_laneselect(vOne, vZero, vMask);

    // Update speech probability p(k) = 0.2*p_prev + 0.8*I(k)
    const vPPrev = v128.load(PTR_SPEECH_P + off);
    const vP = f32x4.relaxed_madd(vAlphaP, vPPrev, f32x4.mul(vOneMinusP, vInd));
    v128.store(PTR_SPEECH_P + off, vP);

    // Time-varying smoothing alpha_tilde = alpha_d + (1 - alpha_d) * p(k)
    const vOneMinusAlphaD = f32x4.sub(vOne, vAlphaD);
    const vAlphaTilde = f32x4.relaxed_madd(vOneMinusAlphaD, vP, vAlphaD);
    const vBeta = f32x4.sub(vOne, vAlphaTilde);

    // Noise PSD update: lambda_d = alpha_tilde * lambda_d + (1 - alpha_tilde) * |Y|^2
    const vNoiseOld = v128.load(PTR_NOISE_PSD + off);
    const vY2 = v128.load(PTR_CUR_MAG2 + off);
    const vNoiseNew = f32x4.relaxed_madd(vAlphaTilde, vNoiseOld, f32x4.mul(vBeta, vY2));
    v128.store(PTR_NOISE_PSD + off, f32x4.relaxed_max(vNoiseNew, vEps));
  }
  // Keep compiler from dropping vAlphaS/vOneMinus unused
  if (false) {
    store<f32>(PTR_STMP, f32x4.extract_lane(f32x4.add(vAlphaS, vOneMinus), 0));
  }
}
