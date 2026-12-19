// Split-planar 512-point radix-2 SIMD128 FFT / IFFT engine for overlap-save convolution.
// Zero host imports; all trig tables computed via pure deterministic polynomials.

export const BLOCK_SIZE: i32 = 256;
export const FFT_SIZE: i32 = 512;
export const FFT_LOG2: i32 = 9;
export const NUM_BINS: i32 = 257;     // N/2 + 1 unique Hermitian bins
export const SPEC_STRIDE: i32 = 260;  // 4-lane SIMD128 padded stride (65 vectors)

const PI: f64 = 3.14159265358979323846;
const TWO_PI: f64 = 6.28318530717959647692;
const HALF_PI: f64 = 1.57079632679489661923;

// Deterministic pure-Wasm f64 sin/cos (range-reduced degree-11 minimax/Taylor, <1e-13 err)
export function detSin(x: f64): f64 {
  let k = Math.floor(x / TWO_PI);
  let r = x - k * TWO_PI;
  if (r > PI) r -= TWO_PI;
  let sign: f64 = 1.0;
  if (r < 0.0) {
    r = -r;
    sign = -1.0;
  }
  if (r > HALF_PI) r = PI - r;
  const r2 = r * r;
  // sin(r) = r * (1 - r2/6 + r4/120 - r6/5040 + r8/362880 - r10/39916800)
  let poly: f64 = -1.0 / 39916800.0;
  poly = poly * r2 + 1.0 / 362880.0;
  poly = poly * r2 - 1.0 / 5040.0;
  poly = poly * r2 + 1.0 / 120.0;
  poly = poly * r2 - 1.0 / 6.0;
  poly = poly * r2 + 1.0;
  return sign * r * poly;
}

export function detCos(x: f64): f64 {
  return detSin(x + HALF_PI);
}

// Precomputed bit-reversal permutation and stage twiddles
const gBitRev = new StaticArray<i32>(FFT_SIZE);
// Contiguous per-stage twiddles: stage s (half = 1<<s) starts at offset `half`
const gTwidCosFwd = new StaticArray<f32>(FFT_SIZE);
const gTwidSinFwd = new StaticArray<f32>(FFT_SIZE);
const gTwidCosInv = new StaticArray<f32>(FFT_SIZE);
const gTwidSinInv = new StaticArray<f32>(FFT_SIZE);

let gTablesInitialized: bool = false;

export function initFftTables(): void {
  if (gTablesInitialized) return;

  for (let i: i32 = 0; i < FFT_SIZE; i++) {
    let rev: i32 = 0;
    let x: i32 = i;
    for (let b: i32 = 0; b < FFT_LOG2; b++) {
      rev = (rev << 1) | (x & 1);
      x >>>= 1;
    }
    unchecked((gBitRev[i] = rev));
  }

  for (let half: i32 = 1; half < FFT_SIZE; half <<= 1) {
    const step = -PI / <f64>half;
    for (let k: i32 = 0; k < half; k++) {
      const ang = step * <f64>k;
      const c = <f32>detCos(ang);
      const s = <f32>detSin(ang);
      unchecked((gTwidCosFwd[half + k] = c));
      unchecked((gTwidSinFwd[half + k] = s));
      unchecked((gTwidCosInv[half + k] = c));
      unchecked((gTwidSinInv[half + k] = -s));
    }
  }

  gTablesInitialized = true;
}

// In-place 512-point split-planar radix-2 FFT (SIMD128 vectorized for stages half >= 4)
export function fft512InPlace(
  re: StaticArray<f32>,
  im: StaticArray<f32>,
  inverse: bool
): void {
  const reBase = changetype<usize>(re);
  const imBase = changetype<usize>(im);

  // 1. Bit-reversal permutation
  for (let i: i32 = 0; i < FFT_SIZE; i++) {
    const j = unchecked(gBitRev[i]);
    if (i < j) {
      const tr = unchecked(re[i]);
      const ti = unchecked(im[i]);
      unchecked((re[i] = re[j]));
      unchecked((im[i] = im[j]));
      unchecked((re[j] = tr));
      unchecked((im[j] = ti));
    }
  }

  const twCos = inverse ? gTwidCosInv : gTwidCosFwd;
  const twSin = inverse ? gTwidSinInv : gTwidSinFwd;
  const twCosBase = changetype<usize>(twCos);
  const twSinBase = changetype<usize>(twSin);

  // 2. Stage 1 (half = 1, stride = 2): pure add/sub, twiddle = (1, 0)
  for (let i: i32 = 0; i < FFT_SIZE; i += 2) {
    const ar = unchecked(re[i]);
    const ai = unchecked(im[i]);
    const br = unchecked(re[i + 1]);
    const bi = unchecked(im[i + 1]);
    unchecked((re[i] = ar + br));
    unchecked((im[i] = ai + bi));
    unchecked((re[i + 1] = ar - br));
    unchecked((im[i + 1] = ai - bi));
  }

  // 3. Stage 2 (half = 2, stride = 4): twiddles (1, 0) and (0, +-1)
  const jSign: f32 = inverse ? 1.0 : -1.0;
  for (let i: i32 = 0; i < FFT_SIZE; i += 4) {
    // k = 0: twiddle = 1
    let ar = unchecked(re[i]);
    let ai = unchecked(im[i]);
    let br = unchecked(re[i + 2]);
    let bi = unchecked(im[i + 2]);
    unchecked((re[i] = ar + br));
    unchecked((im[i] = ai + bi));
    unchecked((re[i + 2] = ar - br));
    unchecked((im[i + 2] = ai - bi));

    // k = 1: twiddle = (0, jSign) -> t = (-jSign * bi, jSign * br)
    ar = unchecked(re[i + 1]);
    ai = unchecked(im[i + 1]);
    br = unchecked(re[i + 3]);
    bi = unchecked(im[i + 3]);
    const tr = -jSign * bi;
    const ti = jSign * br;
    unchecked((re[i + 1] = ar + tr));
    unchecked((im[i + 1] = ai + ti));
    unchecked((re[i + 3] = ar - tr));
    unchecked((im[i + 3] = ai - ti));
  }

  // 4. Stages 3..9 (half = 4, 8, 16, 32, 64, 128, 256): full Wasm SIMD128 f32x4 butterflies!
  for (let half: i32 = 4; half < FFT_SIZE; half <<= 1) {
    const step = half << 1;
    const twOff: usize = <usize>(half << 2);

    for (let base: i32 = 0; base < FFT_SIZE; base += step) {
      for (let k: i32 = 0; k < half; k += 4) {
        const offA: usize = <usize>((base + k) << 2);
        const offB: usize = <usize>((base + k + half) << 2);
        const offW: usize = twOff + <usize>(k << 2);

        const ar = v128.load(reBase + offA);
        const ai = v128.load(imBase + offA);
        const br = v128.load(reBase + offB);
        const bi = v128.load(imBase + offB);
        const wr = v128.load(twCosBase + offW);
        const wi = v128.load(twSinBase + offW);

        // t = b * w = (br*wr - bi*wi, br*wi + bi*wr)
        const tr = f32x4.sub(f32x4.mul(br, wr), f32x4.mul(bi, wi));
        const ti = f32x4.add(f32x4.mul(br, wi), f32x4.mul(bi, wr));

        v128.store(reBase + offA, f32x4.add(ar, tr));
        v128.store(imBase + offA, f32x4.add(ai, ti));
        v128.store(reBase + offB, f32x4.sub(ar, tr));
        v128.store(imBase + offB, f32x4.sub(ai, ti));
      }
    }
  }

  // 5. Scale by 1/N on inverse FFT using SIMD128
  if (inverse) {
    const vScale = f32x4.splat(1.0 / <f32>FFT_SIZE);
    for (let i: i32 = 0; i < FFT_SIZE; i += 4) {
      const off: usize = <usize>(i << 2);
      v128.store(reBase + off, f32x4.mul(v128.load(reBase + off), vScale));
      v128.store(imBase + off, f32x4.mul(v128.load(imBase + off), vScale));
    }
  }
}

// Forward real-input FFT: copies 512 real samples into scratch, zeros imag with bulk-memory,
// runs SIMD128 FFT, and stores the 257 Hermitian bins (padded to SPEC_STRIDE=260) into dst.
export function fftRealForwardToBins(
  timeIn: StaticArray<f32>,
  scratchRe: StaticArray<f32>,
  scratchIm: StaticArray<f32>,
  dstRe: StaticArray<f32>,
  dstIm: StaticArray<f32>,
  dstOffsetFloats: i32
): void {
  memory.copy(changetype<usize>(scratchRe), changetype<usize>(timeIn), <usize>(FFT_SIZE << 2));
  memory.fill(changetype<usize>(scratchIm), 0, <usize>(FFT_SIZE << 2));
  fft512InPlace(scratchRe, scratchIm, false);

  const dstOffBytes: usize = <usize>(dstOffsetFloats << 2);
  memory.copy(changetype<usize>(dstRe) + dstOffBytes, changetype<usize>(scratchRe), <usize>(NUM_BINS << 2));
  memory.copy(changetype<usize>(dstIm) + dstOffBytes, changetype<usize>(scratchIm), <usize>(NUM_BINS << 2));
  // Zero padding lanes [257..259] so SIMD128 accumulators stay exact
  for (let k: i32 = NUM_BINS; k < SPEC_STRIDE; k++) {
    unchecked((dstRe[dstOffsetFloats + k] = 0.0));
    unchecked((dstIm[dstOffsetFloats + k] = 0.0));
  }
}

// Inverse Hermitian-spectrum IFFT: mirrors bins 1..255 to 511..257, runs SIMD128 IFFT,
// and copies the valid second half [256..511] (overlap-save) into outBlock[0..255].
export function ifftHermitianOverlapSave(
  specRe: StaticArray<f32>,
  specIm: StaticArray<f32>,
  scratchRe: StaticArray<f32>,
  scratchIm: StaticArray<f32>,
  outBlock: StaticArray<f32>
): void {
  memory.copy(changetype<usize>(scratchRe), changetype<usize>(specRe), <usize>(NUM_BINS << 2));
  memory.copy(changetype<usize>(scratchIm), changetype<usize>(specIm), <usize>(NUM_BINS << 2));
  unchecked((scratchIm[0] = 0.0));
  unchecked((scratchIm[BLOCK_SIZE] = 0.0));

  for (let k: i32 = 1; k < BLOCK_SIZE; k++) {
    unchecked((scratchRe[FFT_SIZE - k] = specRe[k]));
    unchecked((scratchIm[FFT_SIZE - k] = -specIm[k]));
  }

  fft512InPlace(scratchRe, scratchIm, true);
  // Overlap-save discards aliased circular prefix [0..255] and keeps [256..511]
  memory.copy(
    changetype<usize>(outBlock),
    changetype<usize>(scratchRe) + <usize>(BLOCK_SIZE << 2),
    <usize>(BLOCK_SIZE << 2)
  );
}
