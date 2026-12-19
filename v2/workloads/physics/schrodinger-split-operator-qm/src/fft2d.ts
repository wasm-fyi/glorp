// 2D Split-Complex Radix-2 Cooley-Tukey FFT using 128-bit SIMD128 4-column batching.

export const N: i32 = 64;
export const LOG2_N: i32 = 6;
export const GRID_LEN: i32 = N * N;
export const GRID_BYTES: usize = <usize>(GRID_LEN * 4);

const PI_F32: f32 = 3.14159265358979323846;

function bitReverse(x: i32): i32 {
  let v = x;
  let r: i32 = 0;
  for (let b: i32 = 0; b < LOG2_N; b++) {
    r = (r << 1) | (v & 1);
    v >>= 1;
  }
  return r;
}

function fftColumnsSimd(rePtr: usize, imPtr: usize, inverse: bool): void {
  // Bit-reversal row permutation in 4-column SIMD chunks
  for (let r: i32 = 0; r < N; r++) {
    const rev = bitReverse(r);
    if (r < rev) {
      const offA = <usize>(r * N * 4);
      const offB = <usize>(rev * N * 4);
      for (let c: i32 = 0; c < N; c += 4) {
        const co = <usize>(c * 4);
        const ar = v128.load(rePtr + offA + co);
        const ai = v128.load(imPtr + offA + co);
        const br = v128.load(rePtr + offB + co);
        const bi = v128.load(imPtr + offB + co);
        v128.store(rePtr + offA + co, br);
        v128.store(imPtr + offA + co, bi);
        v128.store(rePtr + offB + co, ar);
        v128.store(imPtr + offB + co, ai);
      }
    }
  }

  const sign: f32 = inverse ? 1.0 : -1.0;
  for (let len: i32 = 2; len <= N; len <<= 1) {
    const half = len >> 1;
    const ang = sign * (2.0 * PI_F32 / <f32>len);
    const wStepR = Mathf.cos(ang);
    const wStepI = Mathf.sin(ang);

    for (let start: i32 = 0; start < N; start += len) {
      let wrS: f32 = 1.0;
      let wiS: f32 = 0.0;
      for (let k: i32 = 0; k < half; k++) {
        const wr = f32x4.splat(wrS);
        const wi = f32x4.splat(wiS);
        const row0 = <usize>((start + k) * N * 4);
        const row1 = <usize>((start + k + half) * N * 4);

        for (let c: i32 = 0; c < N; c += 4) {
          const co = <usize>(c * 4);
          const ur = v128.load(rePtr + row0 + co);
          const ui = v128.load(imPtr + row0 + co);
          const vr = v128.load(rePtr + row1 + co);
          const vi = v128.load(imPtr + row1 + co);

          const tr = f32x4.sub(f32x4.mul(vr, wr), f32x4.mul(vi, wi));
          const ti = f32x4.add(f32x4.mul(vr, wi), f32x4.mul(vi, wr));

          v128.store(rePtr + row0 + co, f32x4.add(ur, tr));
          v128.store(imPtr + row0 + co, f32x4.add(ui, ti));
          v128.store(rePtr + row1 + co, f32x4.sub(ur, tr));
          v128.store(imPtr + row1 + co, f32x4.sub(ui, ti));
        }

        const nextWr = wrS * wStepR - wiS * wStepI;
        const nextWi = wrS * wStepI + wiS * wStepR;
        wrS = nextWr;
        wiS = nextWi;
      }
    }
  }
}

function transposeSquare(ptr: usize): void {
  for (let r: i32 = 0; r < N; r++) {
    for (let c: i32 = r + 1; c < N; c++) {
      const a = ptr + <usize>((r * N + c) * 4);
      const b = ptr + <usize>((c * N + r) * 4);
      const tmp = load<f32>(a);
      store<f32>(a, load<f32>(b));
      store<f32>(b, tmp);
    }
  }
}

export function fft2d(rePtr: usize, imPtr: usize, inverse: bool): void {
  fftColumnsSimd(rePtr, imPtr, inverse);
  transposeSquare(rePtr);
  transposeSquare(imPtr);
  fftColumnsSimd(rePtr, imPtr, inverse);
  transposeSquare(rePtr);
  transposeSquare(imPtr);

  if (inverse) {
    const invN2 = f32x4.splat(1.0 / <f32>GRID_LEN);
    for (let i: usize = 0; i < GRID_BYTES; i += 16) {
      v128.store(rePtr + i, f32x4.mul(v128.load(rePtr + i), invN2));
      v128.store(imPtr + i, f32x4.mul(v128.load(imPtr + i), invN2));
    }
  }
}

export function simdComplexMul(
  aRe: usize,
  aIm: usize,
  bRe: usize,
  bIm: usize
): void {
  for (let i: usize = 0; i < GRID_BYTES; i += 16) {
    const ur = v128.load(aRe + i);
    const ui = v128.load(aIm + i);
    const vr = v128.load(bRe + i);
    const vi = v128.load(bIm + i);
    v128.store(aRe + i, f32x4.sub(f32x4.mul(ur, vr), f32x4.mul(ui, vi)));
    v128.store(aIm + i, f32x4.add(f32x4.mul(ur, vi), f32x4.mul(ui, vr)));
  }
}

export function computeNorm(rePtr: usize, imPtr: usize): f32 {
  let acc = f32x4.splat(0.0);
  for (let i: usize = 0; i < GRID_BYTES; i += 16) {
    const vr = v128.load(rePtr + i);
    const vi = v128.load(imPtr + i);
    acc = f32x4.add(acc, f32x4.add(f32x4.mul(vr, vr), f32x4.mul(vi, vi)));
  }
  return (
    f32x4.extract_lane(acc, 0) +
    f32x4.extract_lane(acc, 1) +
    f32x4.extract_lane(acc, 2) +
    f32x4.extract_lane(acc, 3)
  );
}
