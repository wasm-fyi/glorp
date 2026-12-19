import "./abort";
import {
  A_PTR,
  B_PTR,
  X_PTR,
  W_PTR,
  RES_PTR,
  gOuterIters,
  gInnerIters,
  gActiveCount,
  computeResidualAndDual,
  solveNnls,
  simdDot,
} from "./nnls";

var gRngState: u64 = 0;

@inline
function splitmix64(): u64 {
  gRngState += 0x9E3779B97F4A7C15;
  let z = gRngState;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

@inline
function randUnit(): f64 {
  return <f64>(splitmix64() & 0xFFFF) / 65535.0;
}

@inline
function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

@inline
function quantizeF64(v: f64, scale: f64): u64 {
  return <u64>(<i64>Math.round(v * scale));
}

function buildSpectralUnmixingCase(m: i32, n: i32, seed: u64): void {
  gRngState = seed;
  for (let j: i32 = 0; j < n; j++) {
    for (let i: i32 = 0; i < m; i++) {
      const freq = 0.08 * <f64>(j + 1);
      const val =
        0.55 * Math.exp(-0.02 * <f64>((i - (j * m) / n) * (i - (j * m) / n))) +
        0.35 * Math.sin(freq * <f64>(i + 1)) +
        0.25 * (randUnit() - 0.5);
      store<f64>(A_PTR + (<usize>(j * m + i) << 3), val);
    }
  }
  // Sparse ground truth x* >= 0 (~55% zeros) + deterministic residual noise
  for (let i: i32 = 0; i < m; i++) {
    store<f64>(B_PTR + (<usize>i << 3), 0.08 * (randUnit() - 0.5));
  }
  for (let j: i32 = 0; j < n; j++) {
    const xTrue = (j % 5 == 0 || j % 7 == 0) ? (0.4 + 1.2 * randUnit()) : 0.0;
    if (xTrue > 0.0) {
      for (let i: i32 = 0; i < m; i++) {
        const aij = load<f64>(A_PTR + (<usize>(j * m + i) << 3));
        store<f64>(B_PTR + (<usize>i << 3), load<f64>(B_PTR + (<usize>i << 3)) + aij * xTrue);
      }
    }
  }
}

function buildGaussianDeconvCase(m: i32, n: i32, seed: u64): void {
  gRngState = seed;
  for (let j: i32 = 0; j < n; j++) {
    const center = <f64>j * (<f64>m / <f64>n);
    for (let i: i32 = 0; i < m; i++) {
      const d = <f64>i - center;
      const val = Math.exp(-0.18 * d * d) + 0.03 * (randUnit() - 0.5);
      store<f64>(A_PTR + (<usize>(j * m + i) << 3), val);
    }
  }
  for (let i: i32 = 0; i < m; i++) {
    const x = <f64>i / <f64>m;
    const sig =
      Math.max(0.0, Math.sin(3.0 * Math.PI * x)) +
      0.4 * Math.exp(-80.0 * (x - 0.72) * (x - 0.72)) +
      0.04 * (randUnit() - 0.5);
    store<f64>(B_PTR + (<usize>i << 3), sig);
  }
}

function buildRidgeNnlsCase(mData: i32, n: i32, lambda: f64, seed: u64): i32 {
  const mTotal = mData + n;
  gRngState = seed;
  for (let j: i32 = 0; j < n; j++) {
    for (let i: i32 = 0; i < mTotal; i++) {
      let val: f64 = 0.0;
      if (i < mData) {
        val = (randUnit() - 0.5) * 1.1 + 0.25 * Math.cos(0.21 * <f64>((i + 1) * (j + 1)));
      } else if (i - mData == j) {
        val = lambda;
      }
      store<f64>(A_PTR + (<usize>(j * mTotal + i) << 3), val);
    }
  }
  for (let i: i32 = 0; i < mTotal; i++) {
    const b = i < mData ? 0.6 + 0.8 * Math.sin(0.37 * <f64>(i + 1)) : 0.0;
    store<f64>(B_PTR + (<usize>i << 3), b);
  }
  return mTotal;
}

function verifyKktAndHash(hIn: u64, m: i32, n: i32): u64 {
  computeResidualAndDual(m, n);
  let h = mix64(hIn, <u64>gOuterIters);
  h = mix64(h, <u64>gInnerIters);
  h = mix64(h, <u64>gActiveCount);

  for (let j: i32 = 0; j < n; j++) {
    const xj = load<f64>(X_PTR + (<usize>j << 3));
    const wj = load<f64>(W_PTR + (<usize>j << 3));
    if (xj < -1e-12) unreachable();
    if (wj > 1e-7) unreachable();
    if (Math.abs(xj * wj) > 1e-7) unreachable();
    h = mix64(h, quantizeF64(xj, 1e7));
  }

  const resNorm = Math.sqrt(simdDot(RES_PTR, RES_PTR, m));
  h = mix64(h, quantizeF64(resNorm, 1e8));
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 0xCBF29CE484222325;

  // Case 1: Overdetermined spectral unmixing (96 x 48)
  buildSpectralUnmixingCase(96, 48, 0x1122334455667788);
  solveNnls(96, 48, 256);
  h = verifyKktAndHash(h, 96, 48);

  // Case 2: Ill-conditioned non-negative Gaussian deconvolution (80 x 64)
  buildGaussianDeconvCase(80, 64, 0x99AABBCCDDEEFF00);
  solveNnls(80, 64, 320);
  h = verifyKktAndHash(h, 80, 64);

  // Case 3: Tikhonov-regularized NNLS ((48 + 72) x 72 = 120 x 72)
  const m3 = buildRidgeNnlsCase(48, 72, 0.35, 0xCAFEBABE12345678);
  solveNnls(m3, 72, 360);
  h = verifyKktAndHash(h, m3, 72);

  return h;
}
