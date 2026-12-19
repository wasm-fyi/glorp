export const IMG_H: i32 = 16;
export const IMG_W: i32 = 16;
export const IMG_HW: i32 = IMG_H * IMG_W;
export const NUM_LAYERS: i32 = 3;
export const MAX_ACT: i32 = 12 * IMG_HW;
export const TOTAL_WEIGHTS: i32 = 8 * 4 * 9 + 12 * 8 * 9 + 8 * 12 * 9; // 2016
export const TOTAL_OUT_CH: i32 = 8 + 12 + 8; // 28

export const layerInCh = StaticArray.fromArray<i32>([4, 8, 12]);
export const layerOutCh = StaticArray.fromArray<i32>([8, 12, 8]);
export const layerWOff = StaticArray.fromArray<i32>([0, 288, 1152]);
export const layerChOff = StaticArray.fromArray<i32>([0, 8, 20]);

export const weightsRaw = new StaticArray<f32>(TOTAL_WEIGHTS);
export const weightsFolded = new StaticArray<f32>(TOTAL_WEIGHTS);
export const weightsQ = new StaticArray<i8>(TOTAL_WEIGHTS);
export const weightScales = new StaticArray<f32>(TOTAL_OUT_CH);

export const biasRaw = new StaticArray<f32>(TOTAL_OUT_CH);
export const biasFolded = new StaticArray<f32>(TOTAL_OUT_CH);

export const bnMean = new StaticArray<f32>(TOTAL_OUT_CH);
export const bnVar = new StaticArray<f32>(TOTAL_OUT_CH);
export const bnGamma = new StaticArray<f32>(TOTAL_OUT_CH);
export const bnBeta = new StaticArray<f32>(TOTAL_OUT_CH);

export const actBufA = new StaticArray<f32>(MAX_ACT);
export const actBufB = new StaticArray<f32>(MAX_ACT);
export const actRef = new StaticArray<f32>(MAX_ACT);
export const actQ = new StaticArray<i8>(MAX_ACT);
export const actQOut = new StaticArray<i8>(MAX_ACT);

// Activation quantization parameters per layer boundary (input + 3 layer outputs)
export const actScales = new StaticArray<f32>(NUM_LAYERS + 1);
export const actOptBins = new StaticArray<i32>(NUM_LAYERS + 1);

@inline
export function relu6(v: f32): f32 {
  if (v <= 0.0) return 0.0;
  if (v >= 6.0) return 6.0;
  return v;
}

export function conv2d3x3(
  input: StaticArray<f32>,
  output: StaticArray<f32>,
  weights: StaticArray<f32>,
  bias: StaticArray<f32>,
  wOff: i32,
  chOff: i32,
  inC: i32,
  outC: i32,
  applyRelu6: bool
): void {
  for (let oc: i32 = 0; oc < outC; oc++) {
    const b = unchecked(bias[chOff + oc]);
    const outBase = oc * IMG_HW;
    const wOcBase = wOff + oc * inC * 9;

    for (let y: i32 = 0; y < IMG_H; y++) {
      for (let x: i32 = 0; x < IMG_W; x++) {
        let acc: f32 = b;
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
              acc += unchecked(input[rowOff + ix]) * unchecked(weights[kRowOff + (kx + 1)]);
            }
          }
        }
        if (applyRelu6) {
          acc = relu6(acc);
        }
        unchecked((output[outBase + y * IMG_W + x] = acc));
      }
    }
  }
}

export function batchNormReLU6Inplace(
  data: StaticArray<f32>,
  chOff: i32,
  channels: i32,
  eps: f32
): void {
  for (let c: i32 = 0; c < channels; c++) {
    const idx = chOff + c;
    const mean = unchecked(bnMean[idx]);
    const invStd = <f32>(1.0 / Math.sqrt(<f64>unchecked(bnVar[idx]) + <f64>eps));
    const gamma = unchecked(bnGamma[idx]);
    const beta = unchecked(bnBeta[idx]);
    const base = c * IMG_HW;

    for (let p: i32 = 0; p < IMG_HW; p++) {
      const norm = (unchecked(data[base + p]) - mean) * invStd;
      unchecked((data[base + p] = relu6(gamma * norm + beta)));
    }
  }
}
