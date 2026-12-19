export const N_GRID: i32 = 64;
export const N_CELLS: i32 = N_GRID * N_GRID;
export const PI: f32 = 3.141592653589793;
export const TWO_PI: f32 = 6.283185307179586;
export const DOMAIN_L: f32 = 128.0; // meters
export const GRAVITY: f32 = 9.81;

// Base Hermitian spectrum h0(k) and dispersion frequencies omega(k)
export const h0Re = new StaticArray<f32>(N_CELLS);
export const h0Im = new StaticArray<f32>(N_CELLS);
export const omegaK = new StaticArray<f32>(N_CELLS);
export const kxArr = new StaticArray<f32>(N_CELLS);
export const kzArr = new StaticArray<f32>(N_CELLS);
export const invKArr = new StaticArray<f32>(N_CELLS);

// Working complex spectral / spatial buffers (real & imag parts)
export const specHRe = new StaticArray<f32>(N_CELLS);
export const specHIm = new StaticArray<f32>(N_CELLS);
export const specDxRe = new StaticArray<f32>(N_CELLS);
export const specDxIm = new StaticArray<f32>(N_CELLS);
export const specDzRe = new StaticArray<f32>(N_CELLS);
export const specDzIm = new StaticArray<f32>(N_CELLS);
export const specSxRe = new StaticArray<f32>(N_CELLS);
export const specSxIm = new StaticArray<f32>(N_CELLS);
export const specSzRe = new StaticArray<f32>(N_CELLS);
export const specSzIm = new StaticArray<f32>(N_CELLS);

// Quantized surface output (packed RGB normal + height/foam byte per texel)
export const normalRGBA = new StaticArray<u8>(N_CELLS * 4);

function splitmix64(state: u64): u64 {
  let z = state + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
function u64ToUniform(v: u64): f32 {
  const mant = <u32>((v >> 40) & 0xFFFFFF);
  const u = <f32>mant / <f32>16777216.0;
  return u < 1.0e-5 ? <f32>1.0e-5 : u;
}

// Phillips spectrum P_h(k) with capillary high-frequency damping and wind alignment
function phillips(kx: f32, kz: f32, windX: f32, windZ: f32, windSpeed: f32, amp: f32): f32 {
  const k2 = kx * kx + kz * kz;
  if (k2 < 1.0e-8) return 0.0;
  const k = Mathf.sqrt(k2);
  const k4 = k2 * k2;
  const L = (windSpeed * windSpeed) / GRAVITY;
  const kL = k * L;
  const invKL2 = <f32>1.0 / (kL * kL + <f32>1.0e-8);
  const kDotW = (kx * windX + kz * windZ) / k;
  // Suppress waves moving opposite to wind slightly while keeping cross-swell
  let align = kDotW * kDotW;
  if (kDotW < 0.0) align *= 0.25;
  const lCap: f32 = 0.08;
  const damp = Mathf.exp(-k2 * lCap * lCap);
  return amp * (Mathf.exp(-invKL2) / k4) * align * damp;
}

// Initializes tileable Phillips base spectrum h0(k) and quantized dispersion omega(k)
export function initPhillipsSpectrum(): void {
  let rng: u64 = 0x7365615f77617665;
  const windSpeed: f32 = 22.0;
  const amp: f32 = 0.0028;
  const windAngle: f32 = 0.42;
  const windX = Mathf.cos(windAngle);
  const windZ = Mathf.sin(windAngle);
  const halfN = N_GRID >> 1;
  const dk = TWO_PI / DOMAIN_L;
  const invSqrt2: f32 = 0.7071067811865475;
  const baseOmega: f32 = TWO_PI / <f32>200.0; // loopable deep-ocean fundamental

  for (let m: i32 = 0; m < N_GRID; m++) {
    const kz = <f32>(m - halfN) * dk;
    for (let n: i32 = 0; n < N_GRID; n++) {
      const idx = m * N_GRID + n;
      const kx = <f32>(n - halfN) * dk;
      unchecked((kxArr[idx] = kx));
      unchecked((kzArr[idx] = kz));

      const k = Mathf.sqrt(kx * kx + kz * kz);
      unchecked((invKArr[idx] = k > 1.0e-6 ? <f32>1.0 / k : <f32>0.0));

      // Quantized deep-water dispersion relation
      const wRaw = Mathf.sqrt(GRAVITY * k);
      const qSteps = Mathf.floor(wRaw / baseOmega);
      unchecked((omegaK[idx] = qSteps * baseOmega));

      // Box-Muller Gaussian pair
      rng = splitmix64(rng);
      const u1 = u64ToUniform(rng);
      rng = splitmix64(rng);
      const u2 = u64ToUniform(rng);
      const mag = Mathf.sqrt(-<f32>2.0 * Mathf.log(u1));
      const xiRe = mag * Mathf.cos(TWO_PI * u2);
      const xiIm = mag * Mathf.sin(TWO_PI * u2);

      const p = phillips(kx, kz, windX, windZ, windSpeed, amp);
      const scale = invSqrt2 * Mathf.sqrt(p);
      unchecked((h0Re[idx] = xiRe * scale));
      unchecked((h0Im[idx] = xiIm * scale));
    }
  }
}

// Evaluates time-dependent Hermitian spectrum h(k, t) and derives 4 auxiliary spectra:
// Dx, Dz (horizontal chop displacement) and Sx, Sz (surface normal gradients).
export function evaluateSpectrumAtTime(t: f32): void {
  for (let m: i32 = 0; m < N_GRID; m++) {
    // Conjugate index (-kx, -kz) wraps modulo N_GRID around N/2
    const mConj = (N_GRID - m) & (N_GRID - 1);
    for (let n: i32 = 0; n < N_GRID; n++) {
      const nConj = (N_GRID - n) & (N_GRID - 1);
      const idx = m * N_GRID + n;
      const idxConj = mConj * N_GRID + nConj;

      const phase = unchecked(omegaK[idx]) * t;
      const c = Mathf.cos(phase);
      const s = Mathf.sin(phase);

      const aRe = unchecked(h0Re[idx]);
      const aIm = unchecked(h0Im[idx]);
      const bRe = unchecked(h0Re[idxConj]);
      const bIm = -unchecked(h0Im[idxConj]); // h0*(-k)

      // h(k, t) = h0(k)*exp(i*w*t) + h0*(-k)*exp(-i*w*t)
      const hRe = (aRe * c - aIm * s) + (bRe * c + bIm * s);
      const hIm = (aRe * s + aIm * c) + (-bRe * s + bIm * c);

      unchecked((specHRe[idx] = hRe));
      unchecked((specHIm[idx] = hIm));

      const kx = unchecked(kxArr[idx]);
      const kz = unchecked(kzArr[idx]);
      const invK = unchecked(invKArr[idx]);

      // Horizontal chop: D(k,t) = -i * (k/|k|) * h(k,t) => (-i)*(re + i*im) = im - i*re
      const kxNorm = kx * invK;
      const kzNorm = kz * invK;
      unchecked((specDxRe[idx] = kxNorm * hIm));
      unchecked((specDxIm[idx] = -kxNorm * hRe));
      unchecked((specDzRe[idx] = kzNorm * hIm));
      unchecked((specDzIm[idx] = -kzNorm * hRe));

      // Surface slopes: S(k,t) = i * k * h(k,t) => i*(re + i*im) = -im + i*re
      unchecked((specSxRe[idx] = -kx * hIm));
      unchecked((specSxIm[idx] = kx * hRe));
      unchecked((specSzRe[idx] = -kz * hIm));
      unchecked((specSzIm[idx] = kz * hRe));
    }
  }
}
