import { N, N2 } from "./phantom";

const LOG2_N: i32 = 5; // 32 = 2^5

// Precomputed 5-bit reversal & stage twiddle tables for N=32
const bitRev = new StaticArray<i32>(N);
const cosTbl = new StaticArray<f32>(N >> 1);
const sinTbl = new StaticArray<f32>(N >> 1);
let tablesReady: bool = false;

export function ensureFftTables(): void {
  if (tablesReady) return;
  for (let i = 0; i < N; i++) {
    let x = i;
    let r = 0;
    for (let b = 0; b < LOG2_N; b++) {
      r = (r << 1) | (x & 1);
      x >>= 1;
    }
    bitRev[i] = r;
  }
  const half = N >> 1;
  for (let k = 0; k < half; k++) {
    const ang = -2.0 * Math.PI * f64(k) / f64(N);
    cosTbl[k] = f32(Math.cos(ang));
    sinTbl[k] = f32(Math.sin(ang));
  }
  tablesReady = true;
}

@inline
function fft1dStridedScalar(
  rePtr: usize,
  imPtr: usize,
  baseIdx: i32,
  stride: i32
): void {
  // Bit-reversal permutation
  for (let i = 0; i < N; i++) {
    const j = bitRev[i];
    if (i < j) {
      const pi = usize(baseIdx + i * stride) << 2;
      const pj = usize(baseIdx + j * stride) << 2;
      const tr = load<f32>(rePtr + pi);
      const ti = load<f32>(imPtr + pi);
      store<f32>(rePtr + pi, load<f32>(rePtr + pj));
      store<f32>(imPtr + pi, load<f32>(imPtr + pj));
      store<f32>(rePtr + pj, tr);
      store<f32>(imPtr + pj, ti);
    }
  }

  // Radix-2 DIF/DIT butterflies
  for (let size = 2; size <= N; size <<= 1) {
    const half = size >> 1;
    const step = N / size;
    for (let start = 0; start < N; start += size) {
      for (let k = 0; k < half; k++) {
        const twIdx = k * step;
        const wr = cosTbl[twIdx];
        const wi = sinTbl[twIdx];
        const p1 = usize(baseIdx + (start + k) * stride) << 2;
        const p2 = usize(baseIdx + (start + k + half) * stride) << 2;

        const ur = load<f32>(rePtr + p1);
        const ui = load<f32>(imPtr + p1);
        const vr = load<f32>(rePtr + p2);
        const vi = load<f32>(imPtr + p2);

        const tr = vr * wr - vi * wi;
        const ti = vr * wi + vi * wr;

        store<f32>(rePtr + p1, ur + tr);
        store<f32>(imPtr + p1, ui + ti);
        store<f32>(rePtr + p2, ur - tr);
        store<f32>(imPtr + p2, ui - ti);
      }
    }
  }
}

/// 4-wide relaxed-SIMD FFT along Y or Z where 4 adjacent X elements share identical twiddles.
@inline
function fft1dStrided4x(
  rePtr: usize,
  imPtr: usize,
  baseIdx: i32,
  stride: i32
): void {
  for (let i = 0; i < N; i++) {
    const j = bitRev[i];
    if (i < j) {
      const pi = usize(baseIdx + i * stride) << 2;
      const pj = usize(baseIdx + j * stride) << 2;
      const tr = v128.load(rePtr + pi);
      const ti = v128.load(imPtr + pi);
      v128.store(rePtr + pi, v128.load(rePtr + pj));
      v128.store(imPtr + pi, v128.load(imPtr + pj));
      v128.store(rePtr + pj, tr);
      v128.store(imPtr + pj, ti);
    }
  }

  for (let size = 2; size <= N; size <<= 1) {
    const half = size >> 1;
    const step = N / size;
    for (let start = 0; start < N; start += size) {
      for (let k = 0; k < half; k++) {
        const twIdx = k * step;
        const wr = f32x4.splat(cosTbl[twIdx]);
        const wi = f32x4.splat(sinTbl[twIdx]);
        const p1 = usize(baseIdx + (start + k) * stride) << 2;
        const p2 = usize(baseIdx + (start + k + half) * stride) << 2;

        const ur = v128.load(rePtr + p1);
        const ui = v128.load(imPtr + p1);
        const vr = v128.load(rePtr + p2);
        const vi = v128.load(imPtr + p2);

        // tr = vr * wr - vi * wi ; ti = vr * wi + vi * wr using relaxed FMA
        const tr = f32x4.relaxed_nmadd(vi, wi, f32x4.mul(vr, wr));
        const ti = f32x4.relaxed_madd(vr, wi, f32x4.mul(vi, wr));

        v128.store(rePtr + p1, f32x4.add(ur, tr));
        v128.store(imPtr + p1, f32x4.add(ui, ti));
        v128.store(rePtr + p2, f32x4.sub(ur, tr));
        v128.store(imPtr + p2, f32x4.sub(ui, ti));
      }
    }
  }
}

export function fft3dForward(rePtr: usize, imPtr: usize): void {
  ensureFftTables();

  // Pass 1: along X (stride = 1), N * N rows
  for (let z = 0; z < N; z++) {
    for (let y = 0; y < N; y++) {
      fft1dStridedScalar(rePtr, imPtr, (z * N + y) * N, 1);
    }
  }

  // Pass 2: along Y (stride = N), vectorized 4-wide over X
  for (let z = 0; z < N; z++) {
    for (let x = 0; x < N; x += 4) {
      fft1dStrided4x(rePtr, imPtr, z * N2 + x, N);
    }
  }

  // Pass 3: along Z (stride = N2), vectorized 4-wide over X
  for (let y = 0; y < N; y++) {
    for (let x = 0; x < N; x += 4) {
      fft1dStrided4x(rePtr, imPtr, y * N + x, N2);
    }
  }
}
