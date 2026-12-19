import {
  NUM_LAYERS,
  bnBeta,
  bnGamma,
  bnMean,
  bnVar,
  biasFolded,
  biasRaw,
  layerChOff,
  layerInCh,
  layerOutCh,
  layerWOff,
  weightsFolded,
  weightsRaw,
} from "./graph";

/**
 * Folds Conv2d(W, b) + BatchNorm2d(mean, var, gamma, beta, eps) into
 * equivalent Conv2d(W', b'):
 *   scale = gamma / sqrt(var + eps)
 *   W'[c, ...] = W[c, ...] * scale[c]
 *   b'[c]      = beta[c] + (b[c] - mean[c]) * scale[c]
 */
export function foldConvBatchNormLayer(
  inC: i32,
  outC: i32,
  wOff: i32,
  chOff: i32,
  eps: f32
): void {
  const kernelPerOut = inC * 9;
  for (let oc: i32 = 0; oc < outC; oc++) {
    const cIdx = chOff + oc;
    const scale: f32 =
      unchecked(bnGamma[cIdx]) /
      <f32>Math.sqrt(<f64>unchecked(bnVar[cIdx]) + <f64>eps);

    const wBase = wOff + oc * kernelPerOut;
    for (let k: i32 = 0; k < kernelPerOut; k++) {
      unchecked((weightsFolded[wBase + k] = weightsRaw[wBase + k] * scale));
    }

    const foldedB =
      unchecked(bnBeta[cIdx]) +
      (unchecked(biasRaw[cIdx]) - unchecked(bnMean[cIdx])) * scale;
    unchecked((biasFolded[cIdx] = foldedB));
  }
}

export function foldAllLayers(eps: f32): void {
  for (let l: i32 = 0; l < NUM_LAYERS; l++) {
    foldConvBatchNormLayer(
      unchecked(layerInCh[l]),
      unchecked(layerOutCh[l]),
      unchecked(layerWOff[l]),
      unchecked(layerChOff[l]),
      eps
    );
  }
}
