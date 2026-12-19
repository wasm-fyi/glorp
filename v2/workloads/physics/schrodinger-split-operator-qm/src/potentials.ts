import { GRID_BYTES, GRID_LEN, N } from "./fft2d";

const PI_F32: f32 = 3.14159265358979323846;

export function initGaussianWavepacket(
  rePtr: usize,
  imPtr: usize,
  dx: f32,
  x0: f32,
  y0: f32,
  sigma: f32,
  kx0: f32,
  ky0: f32
): void {
  const half = <f32>N * 0.5;
  const inv2s2: f32 = 1.0 / (2.0 * sigma * sigma);
  let norm2: f32 = 0.0;

  for (let iy: i32 = 0; iy < N; iy++) {
    const y = (<f32>iy - half) * dx;
    const dy = y - y0;
    for (let ix: i32 = 0; ix < N; ix++) {
      const x = (<f32>ix - half) * dx;
      const dxp = x - x0;
      const env = Mathf.exp(-(dxp * dxp + dy * dy) * inv2s2);
      const ph = kx0 * x + ky0 * y;
      const re = env * Mathf.cos(ph);
      const im = env * Mathf.sin(ph);
      const off = <usize>((iy * N + ix) * 4);
      store<f32>(rePtr + off, re);
      store<f32>(imPtr + off, im);
      norm2 += re * re + im * im;
    }
  }

  const invNorm: f32 = <f32>1.0 / Mathf.sqrt(norm2);
  const vNorm = f32x4.splat(invNorm);
  for (let i: usize = 0; i < GRID_BYTES; i += 16) {
    v128.store(rePtr + i, f32x4.mul(v128.load(rePtr + i), vNorm));
    v128.store(imPtr + i, f32x4.mul(v128.load(imPtr + i), vNorm));
  }
}

export function buildKineticOperator(
  kRePtr: usize,
  kImPtr: usize,
  dx: f32,
  dt: f32,
  mass: f32
): void {
  const lSpan: f32 = <f32>N * dx;
  const dk: f32 = (2.0 * PI_F32) / lSpan;
  const coeff: f32 = dt / (2.0 * mass);

  for (let iy: i32 = 0; iy < N; iy++) {
    const kyI: i32 = iy < (N >> 1) ? iy : iy - N;
    const ky = <f32>kyI * dk;
    const ky2 = ky * ky;
    for (let ix: i32 = 0; ix < N; ix++) {
      const kxI: i32 = ix < (N >> 1) ? ix : ix - N;
      const kx = <f32>kxI * dk;
      const phase = -coeff * (kx * kx + ky2);
      const off = <usize>((iy * N + ix) * 4);
      store<f32>(kRePtr + off, Mathf.cos(phase));
      store<f32>(kImPtr + off, Mathf.sin(phase));
    }
  }
}

export function buildPotentialOperatorFromV(
  potPtr: usize,
  vRePtr: usize,
  vImPtr: usize,
  halfDt: f32
): void {
  for (let i: i32 = 0; i < GRID_LEN; i++) {
    const off = <usize>(i * 4);
    const v = load<f32>(potPtr + off);
    const phase = -v * halfDt;
    store<f32>(vRePtr + off, Mathf.cos(phase));
    store<f32>(vImPtr + off, Mathf.sin(phase));
  }
}

// Rectangular barrier at x in [xMin, xMax] with smooth edge transition
export function fillBarrierPotential(
  potPtr: usize,
  dx: f32,
  xMin: f32,
  xMax: f32,
  v0: f32
): void {
  const half = <f32>N * 0.5;
  memory.fill(potPtr, 0, GRID_BYTES);
  for (let iy: i32 = 0; iy < N; iy++) {
    for (let ix: i32 = 0; ix < N; ix++) {
      const x = (<f32>ix - half) * dx;
      if (x >= xMin && x <= xMax) {
        store<f32>(potPtr + <usize>((iy * N + ix) * 4), v0);
      }
    }
  }
}

// Double-slit wall at x in [xMin, xMax] with two open slits centered at +/- slitOffset
export function fillDoubleSlitPotential(
  potPtr: usize,
  dx: f32,
  xMin: f32,
  xMax: f32,
  slitOffset: f32,
  slitHalfW: f32,
  vWall: f32
): void {
  const half = <f32>N * 0.5;
  memory.fill(potPtr, 0, GRID_BYTES);
  for (let iy: i32 = 0; iy < N; iy++) {
    const y = (<f32>iy - half) * dx;
    const inSlit1 = Mathf.abs(y - slitOffset) <= slitHalfW;
    const inSlit2 = Mathf.abs(y + slitOffset) <= slitHalfW;
    for (let ix: i32 = 0; ix < N; ix++) {
      const x = (<f32>ix - half) * dx;
      if (x >= xMin && x <= xMax && !inSlit1 && !inSlit2) {
        store<f32>(potPtr + <usize>((iy * N + ix) * 4), vWall);
      }
    }
  }
}

// 2D anisotropic harmonic oscillator + central Gaussian scattering bump
export function fillHarmonicBumpPotential(
  potPtr: usize,
  dx: f32,
  kx: f32,
  ky: f32,
  bumpV: f32,
  bumpW: f32
): void {
  const half = <f32>N * 0.5;
  const invW2: f32 = <f32>1.0 / (bumpW * bumpW);
  for (let iy: i32 = 0; iy < N; iy++) {
    const y = (<f32>iy - half) * dx;
    for (let ix: i32 = 0; ix < N; ix++) {
      const x = (<f32>ix - half) * dx;
      const r2: f32 = x * x + y * y;
      const v: f32 = <f32>0.5 * (kx * x * x + ky * y * y) + bumpV * Mathf.exp(-r2 * invW2);
      store<f32>(potPtr + <usize>((iy * N + ix) * 4), v);
    }
  }
}
