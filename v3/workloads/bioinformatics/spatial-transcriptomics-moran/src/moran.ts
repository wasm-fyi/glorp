import {
  csrColIdx,
  csrRowPtr,
  csrRowSum,
  csrWeights,
  s0Total,
  s1Total,
  s2Total,
} from "./delaunay_csr";
import { kurtosisArr, N_GENES, N_SPOTS, zExprPtr } from "./tissue";

export const moranI = new StaticArray<f64>(N_GENES);
export const moranZ = new StaticArray<f64>(N_GENES);
export const gearyC = new StaticArray<f64>(N_GENES);
export const rankedGeneIdx = new StaticArray<i32>(N_GENES);
export const hotspotCount = new StaticArray<i32>(N_GENES);

// Temporary spatial-lag vector L = W * z (padded to multiple of 4)
const lagPtr: usize = memory.data(N_SPOTS * 4);

@inline
function hsumF32x4(v: v128): f32 {
  const s1 = f32x4.add(v, i32x4.shuffle(v, v, 2, 3, 0, 1));
  const s2 = f32x4.add(s1, i32x4.shuffle(s1, s1, 1, 0, 3, 2));
  return f32x4.extract_lane(s2, 0);
}

/// Relaxed-SIMD dot product of z and lag over N_SPOTS (240 = 60 x 4 lanes)
function relaxedDotRow(ptrA: usize, ptrB: usize): f64 {
  let acc = f32x4.splat(0.0);
  let i = 0;
  while (i + 4 <= N_SPOTS) {
    const off = usize(i) << 2;
    const va = v128.load(ptrA + off);
    const vb = v128.load(ptrB + off);
    acc = f32x4.relaxed_madd(va, vb, acc);
    i += 4;
  }
  return f64(hsumF32x4(acc));
}

/// Compute global Moran's I, analytic randomization Z-score, Geary's C,
/// and Getis-Ord Gi* local hotspot counts across all 28 genes.
export function computeMoranAndHotspots(): void {
  const nF = f64(N_SPOTS);
  const expectedI = -1.0 / (nF - 1.0);
  const s0Sq = s0Total * s0Total;
  const n2 = nF * nF;

  for (let g = 0; g < N_GENES; g++) {
    const zPtr = zExprPtr + usize(g * N_SPOTS) * 4;

    // 1. Compute spatial lag W * z and Geary numerator sum_i sum_j w_ij (z_i - z_j)^2
    let gearyNum = 0.0;
    for (let i = 0; i < N_SPOTS; i++) {
      const zi = f64(load<f32>(zPtr + (usize(i) << 2)));
      const start = csrRowPtr[i];
      const end = csrRowPtr[i + 1];
      let lag = 0.0;
      for (let e = start; e < end; e++) {
        const j = csrColIdx[e];
        const w = f64(csrWeights[e]);
        const zj = f64(load<f32>(zPtr + (usize(j) << 2)));
        lag += w * zj;
        const diff = zi - zj;
        gearyNum += w * diff * diff;
      }
      store<f32>(lagPtr + (usize(i) << 2), f32(lag));
    }

    // 2. Relaxed-SIMD inner products z^T (W z) and z^T z
    const crossSum = relaxedDotRow(zPtr, lagPtr);
    const normSum = relaxedDotRow(zPtr, zPtr);

    const mI = (nF / s0Total) * (crossSum / Math.max(1e-12, normSum));
    const gC = ((nF - 1.0) / (2.0 * s0Total)) * (gearyNum / Math.max(1e-12, normSum));
    moranI[g] = mI;
    gearyC[g] = gC;

    // 3. Analytic randomization variance of Moran's I
    const b2 = kurtosisArr[g];
    const num1 = nF * ((n2 - 3.0 * nF + 3.0) * s1Total - nF * s2Total + 3.0 * s0Sq);
    const num2 = b2 * ((n2 - nF) * s1Total - 2.0 * nF * s2Total + 6.0 * s0Sq);
    const den = (nF - 1.0) * (nF - 2.0) * (nF - 3.0) * s0Sq;
    const varI = Math.max(1e-12, (num1 - num2) / den - expectedI * expectedI);
    moranZ[g] = (mI - expectedI) / Math.sqrt(varI);

    // 4. Local Getis-Ord Gi* hotspot detector (count significant |Gi*| > 1.96)
    let hot = 0;
    for (let i = 0; i < N_SPOTS; i++) {
      const start = csrRowPtr[i];
      const end = csrRowPtr[i + 1];
      const zi = f64(load<f32>(zPtr + (usize(i) << 2)));
      let sumWjZj = zi; // self weight = 1.0 in Gi*
      let sumW = 1.0;
      let sumW2 = 1.0;
      for (let e = start; e < end; e++) {
        const j = csrColIdx[e];
        const w = f64(csrWeights[e]);
        sumWjZj += w * f64(load<f32>(zPtr + (usize(j) << 2)));
        sumW += w;
        sumW2 += w * w;
      }
      // Since z is standardized (mean=0, var=1), Gi* = sumWjZj / sqrt((N * sumW2 - sumW^2)/(N-1))
      const gDen = Math.sqrt(Math.max(1e-12, (nF * sumW2 - sumW * sumW) / (nF - 1.0)));
      const giStar = sumWjZj / gDen;
      if (Math.abs(giStar) > 1.96) hot++;
    }
    hotspotCount[g] = hot;
    rankedGeneIdx[g] = g;
  }

  // Insertion sort genes by Moran's I Z-score descending
  for (let i = 1; i < N_GENES; i++) {
    const key = rankedGeneIdx[i];
    const keyZ = moranZ[key];
    let j = i - 1;
    while (j >= 0 && moranZ[rankedGeneIdx[j]] < keyZ) {
      rankedGeneIdx[j + 1] = rankedGeneIdx[j];
      j--;
    }
    rankedGeneIdx[j + 1] = key;
  }
}
