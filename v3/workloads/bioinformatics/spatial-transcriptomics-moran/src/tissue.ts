export const GRID_ROWS: i32 = 15;
export const GRID_COLS: i32 = 16;
export const N_SPOTS: i32 = GRID_ROWS * GRID_COLS; // 240
export const N_GENES: i32 = 28;

export const spotX = new StaticArray<f64>(N_SPOTS);
export const spotY = new StaticArray<f64>(N_SPOTS);

// Z-score matrix: N_GENES x N_SPOTS (240 is divisible by 4 for SIMD!)
export const zExprPtr: usize = memory.data(N_GENES * N_SPOTS * 4);
export const meanArr = new StaticArray<f64>(N_GENES);
export const kurtosisArr = new StaticArray<f64>(N_GENES);

let rngState: u64 = 0;

function nextU64(): u64 {
  rngState += 0x9E3779B97F4A7C15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function nextF64(): f64 {
  return f64(nextU64() >> 11) * (1.0 / 9007199254740992.0);
}

export function synthesizeVisiumTissue(seed: u64, jitterScale: f64): void {
  rngState = seed;

  // 1. Hexagonal Visium-like tissue spot lattice with deterministic jitter
  let idx = 0;
  for (let r = 0; r < GRID_ROWS; r++) {
    const yBase = f64(r) * 0.8660254;
    const xShift = (r & 1) != 0 ? 0.5 : 0.0;
    for (let c = 0; c < GRID_COLS; c++) {
      const xBase = f64(c) + xShift;
      const jx = (nextF64() - 0.5) * jitterScale;
      const jy = (nextF64() - 0.5) * jitterScale;
      spotX[idx] = xBase + jx;
      spotY[idx] = yBase + jy;
      idx++;
    }
  }

  const cx = 7.75;
  const cy = 6.06;

  // 2. Synthesize 28 genes across 4 spatial archetypes and standardize to Z-scores
  for (let g = 0; g < N_GENES; g++) {
    const arch = g / 7;
    const rowPtr = zExprPtr + usize(g * N_SPOTS) * 4;
    let sum = 0.0;
    let sum2 = 0.0;

    for (let i = 0; i < N_SPOTS; i++) {
      const dx = spotX[i] - cx;
      const dy = spotY[i] - cy;
      const r2 = dx * dx + dy * dy;
      const rDist = Math.sqrt(r2);
      const noise = (nextF64() - 0.5) * 0.36;
      let val = 0.0;

      if (arch == 0) {
        // Tumor-core radial hotspot
        const sigma = 2.8 + f64(g % 7) * 0.35;
        val = 3.5 * Math.exp(-r2 / (2.0 * sigma * sigma)) + noise;
      } else if (arch == 1) {
        // Cortical laminar gradient + wave
        const phase = 0.35 * spotX[i] + 0.25 * spotY[i] + f64(g % 7) * 0.4;
        val = 1.6 + 1.4 * Math.sin(phase) + 0.12 * spotY[i] + noise;
      } else if (arch == 2) {
        // Immune-infiltrate annular ring around radius ~4.2
        const dRing = rDist - 4.2;
        val = 2.9 * Math.exp(-(dRing * dRing) / 1.8) + noise;
      } else {
        // Spatially random housekeeping/noise gene
        val = 1.2 + (nextF64() - 0.5) * 1.4;
      }

      if (val < 0.0) val = 0.0;
      const logVal = Math.log(1.0 + val);
      store<f32>(rowPtr + (usize(i) << 2), f32(logVal));
      sum += logVal;
      sum2 += logVal * logVal;
    }

    const mu = sum / f64(N_SPOTS);
    const varX = Math.max(1e-9, sum2 / f64(N_SPOTS) - mu * mu);
    const invStd = 1.0 / Math.sqrt(varX);
    meanArr[g] = mu;

    let m2 = 0.0;
    let m4 = 0.0;
    for (let i = 0; i < N_SPOTS; i++) {
      const off = rowPtr + (usize(i) << 2);
      const z = (f64(load<f32>(off)) - mu) * invStd;
      store<f32>(off, f32(z));
      const z2 = z * z;
      m2 += z2;
      m4 += z2 * z2;
    }
    // Sample kurtosis b2 = m4 / m2^2 * N (used in analytic Moran's I variance!)
    kurtosisArr[g] = (m4 / f64(N_SPOTS)) / Math.max(1e-12, (m2 / f64(N_SPOTS)) * (m2 / f64(N_SPOTS)));
  }
}
