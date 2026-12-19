import {
  IMG_H,
  IMG_HW,
  IMG_W,
  relu6,
  weightScales,
  weightsFolded,
  weightsQ,
} from "./graph";

export const HIST_BINS: i32 = 1024;
export const QUANT_BINS: i32 = 128;

export const histCounts = new StaticArray<f64>(HIST_BINS);
const pDist = new StaticArray<f64>(HIST_BINS);
const qDist = new StaticArray<f64>(HIST_BINS);

export function resetHistogram(): void {
  for (let i: i32 = 0; i < HIST_BINS; i++) {
    unchecked((histCounts[i] = 0.0));
  }
}

export function accumulateHistogram(
  data: StaticArray<f32>,
  len: i32,
  maxAbs: f64
): void {
  const invRange = maxAbs > 1e-12 ? (<f64>HIST_BINS) / maxAbs : 0.0;
  for (let i: i32 = 0; i < len; i++) {
    const v = <f64>unchecked(data[i]);
    const av = v < 0.0 ? -v : v;
    let bin = <i32>(av * invRange);
    if (bin >= HIST_BINS) bin = HIST_BINS - 1;
    if (bin < 0) bin = 0;
    unchecked((histCounts[bin] += 1.0));
  }
}

/**
 * TensorRT-style symmetric KL-divergence (entropy) int8 threshold calibrator.
 * Compares the full empirical distribution P over [0, HIST_BINS) against
 * candidate 128-bin quantized & clipped distributions Q(T) for T in [256, HIST_BINS].
 * Returns the optimal bin index T* minimizing D_KL(P || Q).
 */
export function findOptimalKLThresholdBin(): i32 {
  let totalCount: f64 = 0.0;
  for (let i: i32 = 0; i < HIST_BINS; i++) {
    totalCount += unchecked(histCounts[i]);
  }
  if (totalCount <= 0.0) {
    return HIST_BINS;
  }

  const invTotal = 1.0 / totalCount;
  for (let i: i32 = 0; i < HIST_BINS; i++) {
    unchecked((pDist[i] = histCounts[i] * invTotal));
  }

  let bestBin: i32 = HIST_BINS;
  let minDiv: f64 = 1e300;

  for (let t: i32 = 256; t <= HIST_BINS; t += 16) {
    for (let i: i32 = 0; i < HIST_BINS; i++) {
      unchecked((qDist[i] = 0.0));
    }

    const step: f64 = <f64>t / <f64>QUANT_BINS;
    for (let qb: i32 = 0; qb < QUANT_BINS; qb++) {
      const start = <i32>(<f64>qb * step);
      let end = <i32>(<f64>(qb + 1) * step);
      if (end > t) end = t;
      if (end <= start) end = start + 1;

      let bucketMass: f64 = 0.0;
      let nonZeroCount: i32 = 0;
      for (let b: i32 = start; b < end; b++) {
        const pv = unchecked(pDist[b]);
        bucketMass += pv;
        if (pv > 0.0) nonZeroCount++;
      }
      // Tail bins [t, HIST_BINS) clip into the last quantized bucket
      if (qb == QUANT_BINS - 1) {
        for (let b: i32 = t; b < HIST_BINS; b++) {
          bucketMass += unchecked(pDist[b]);
        }
      }

      if (nonZeroCount > 0 && bucketMass > 0.0) {
        const expanded = bucketMass / <f64>nonZeroCount;
        for (let b: i32 = start; b < end; b++) {
          if (unchecked(pDist[b]) > 0.0) {
            unchecked((qDist[b] = expanded));
          }
        }
      }
    }

    let div: f64 = 0.0;
    for (let i: i32 = 0; i < HIST_BINS; i++) {
      const pi = unchecked(pDist[i]);
      if (pi > 1e-15) {
        let qi = unchecked(qDist[i]);
        if (qi < 1e-9) qi = 1e-9;
        div += pi * Math.log(pi / qi);
      }
    }

    if (div < minDiv) {
      minDiv = div;
      bestBin = t;
    }
  }

  return bestBin;
}

@inline
export function quantizeSymmetricI8(val: f32, invScale: f32): i8 {
  const scaled = val * invScale;
  const rounded = scaled >= 0.0 ? <i32>(scaled + 0.5) : <i32>(scaled - 0.5);
  if (rounded > 127) return 127;
  if (rounded < -127) return -127;
  return <i8>rounded;
}

export function quantizeFoldedWeights(
  inC: i32,
  outC: i32,
  wOff: i32,
  chOff: i32
): void {
  const kCount = inC * 9;
  for (let oc: i32 = 0; oc < outC; oc++) {
    const wBase = wOff + oc * kCount;
    let maxAbs: f32 = 1e-6;
    for (let k: i32 = 0; k < kCount; k++) {
      const w = unchecked(weightsFolded[wBase + k]);
      const aw = w < 0.0 ? -w : w;
      if (aw > maxAbs) maxAbs = aw;
    }
    const scale: f32 = maxAbs / <f32>127.0;
    const invScale: f32 = <f32>127.0 / maxAbs;
    unchecked((weightScales[chOff + oc] = scale));
    for (let k: i32 = 0; k < kCount; k++) {
      unchecked((weightsQ[wBase + k] = quantizeSymmetricI8(weightsFolded[wBase + k], invScale)));
    }
  }
}

export function quantizeBufferF32ToI8(
  src: StaticArray<f32>,
  dst: StaticArray<i8>,
  len: i32,
  scale: f32
): void {
  const invScale: f32 = scale > 1e-12 ? 1.0 / scale : 0.0;
  for (let i: i32 = 0; i < len; i++) {
    unchecked((dst[i] = quantizeSymmetricI8(src[i], invScale)));
  }
}

export function conv2d3x3Int8ReLU6(
  inputQ: StaticArray<i8>,
  outputQ: StaticArray<i8>,
  biasF: StaticArray<f32>,
  wOff: i32,
  chOff: i32,
  inC: i32,
  outC: i32,
  inScale: f32,
  outScale: f32
): void {
  const invOutScale: f32 = <f32>1.0 / outScale;
  for (let oc: i32 = 0; oc < outC; oc++) {
    const b = unchecked(biasF[chOff + oc]);
    const deqScale = inScale * unchecked(weightScales[chOff + oc]);
    const outBase = oc * IMG_HW;
    const wOcBase = wOff + oc * inC * 9;

    for (let y: i32 = 0; y < IMG_H; y++) {
      for (let x: i32 = 0; x < IMG_W; x++) {
        let acc: i32 = 0;
        for (let ic: i32 = 0; ic < inC; ic++) {
          const inBase = ic * IMG_HW;
          const wIcBase = wOcBase + ic * 9;
          for (let ky: i32 = -1; ky <= 1; ky++) {
            const iy = y + ky;
            if (iy < 0 || iy >= IMG_H) continue;
            const rowOff = inBase + iy * IMG_W;
            const kRowOff = wIcBase + (ky + 1) * 3;
            for (let kx: i32 = -1; kx <= 1; kx++) {
              const ix = x + kx;
              if (ix < 0 || ix >= IMG_W) continue;
              acc += (<i32>unchecked(inputQ[rowOff + ix])) * (<i32>unchecked(weightsQ[kRowOff + (kx + 1)]));
            }
          }
        }
        const fpVal = relu6(<f32>acc * deqScale + b);
        unchecked((outputQ[outBase + y * IMG_W + x] = quantizeSymmetricI8(fpVal, invOutScale)));
      }
    }
  }
}
