import "./abort";
import { foldAllLayers, foldConvBatchNormLayer } from "./fold";
import {
  IMG_HW,
  NUM_LAYERS,
  TOTAL_OUT_CH,
  TOTAL_WEIGHTS,
  actBufA,
  actBufB,
  actOptBins,
  actQ,
  actQOut,
  actRef,
  actScales,
  batchNormReLU6Inplace,
  biasFolded,
  biasRaw,
  bnBeta,
  bnGamma,
  bnMean,
  bnVar,
  conv2d3x3,
  layerChOff,
  layerInCh,
  layerOutCh,
  layerWOff,
  weightScales,
  weightsFolded,
  weightsRaw,
} from "./graph";
import {
  HIST_BINS,
  accumulateHistogram,
  conv2d3x3Int8ReLU6,
  findOptimalKLThresholdBin,
  histCounts,
  quantizeBufferF32ToI8,
  quantizeFoldedWeights,
  resetHistogram,
} from "./quantize";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

let rngState: u64 = 0;

@inline
function nextUniformF32(): f32 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
  z ^= z >>> 31;
  return <f32>(<f64>(z >>> 11) / <f64>(<u64>1 << 53));
}

function initNetworkParameters(): void {
  rngState = 0x424e_464f_4c44_2026;
  for (let i: i32 = 0; i < TOTAL_WEIGHTS; i++) {
    unchecked((weightsRaw[i] = (nextUniformF32() - 0.5) * 0.45));
  }
  for (let c: i32 = 0; c < TOTAL_OUT_CH; c++) {
    unchecked((biasRaw[c] = (nextUniformF32() - 0.5) * 0.2));
    unchecked((bnMean[c] = (nextUniformF32() - 0.5) * 0.6));
    unchecked((bnVar[c] = 0.25 + nextUniformF32() * 1.4));
    unchecked((bnGamma[c] = 0.65 + nextUniformF32() * 0.6));
    unchecked((bnBeta[c] = 0.35 + nextUniformF32() * 0.5));
  }
}

function fillSyntheticInput(sampleIdx: i32, channels: i32): void {
  const phase = <f32>sampleIdx * 0.73;
  for (let c: i32 = 0; c < channels; c++) {
    const base = c * IMG_HW;
    for (let p: i32 = 0; p < IMG_HW; p++) {
      const x = <f32>(p & 15) * 0.25;
      const y = <f32>(p >>> 4) * 0.25;
      let z: u64 =
        ((<u64>sampleIdx + 1) * 0x9e3779b97f4a7c15) ^
        ((<u64>c + 1) * 0xbf58476d1ce4e5b9) ^
        ((<u64>p + 1) * 0x94d049bb133111eb);
      z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
      z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
      z ^= z >>> 31;
      const noise = <f32>(<f64>(z >>> 11) / <f64>(<u64>1 << 53)) - <f32>0.5;
      const v =
        Mathf.sin(x + phase + <f32>c * 0.6) * Mathf.cos(y - phase * 0.5) * 2.2 +
        noise * 0.8;
      unchecked((actBufA[base + p] = v));
    }
  }
}

function verifyGoldenFoldAndKL(): bool {
  // Golden BatchNorm fold check: W=2.0, b=1.0, mean=3.0, var=4.0 (eps=0 -> std=2), gamma=4.0, beta=-1.0
  // scale = 4/2 = 2 -> W' = 4.0, b' = -1.0 + (1.0 - 3.0)*2 = -5.0
  unchecked((weightsRaw[0] = 2.0));
  unchecked((biasRaw[0] = 1.0));
  unchecked((bnMean[0] = 3.0));
  unchecked((bnVar[0] = 4.0));
  unchecked((bnGamma[0] = 4.0));
  unchecked((bnBeta[0] = -1.0));
  foldConvBatchNormLayer(1, 1, 0, 0, 0.0);
  if (Mathf.abs(unchecked(weightsFolded[0]) - 4.0) > 1e-5) return false;
  if (Mathf.abs(unchecked(biasFolded[0]) - -5.0) > 1e-5) return false;

  // Golden KL calibrator check on distribution concentrated below bin 512 with tiny outlier tail
  resetHistogram();
  for (let b: i32 = 0; b < 512; b++) {
    const v = 512 - b;
    unchecked((histCounts[b] = <f64>(v * v)));
  }
  unchecked((histCounts[1000] = 2.0));
  const optBin = findOptimalKLThresholdBin();
  return optBin >= 128 && optBin < 1024;
}

export function benchmark(): u64 {
  if (!verifyGoldenFoldAndKL()) {
    return 0xDEAD0001;
  }

  initNetworkParameters();
  const eps: f32 = 1e-5;
  foldAllLayers(eps);

  // Verify unfused Conv -> BN -> ReLU6 matches folded ConvFolded -> ReLU6
  fillSyntheticInput(0, 4);
  conv2d3x3(actBufA, actBufB, weightsRaw, biasRaw, 0, 0, 4, 8, false);
  batchNormReLU6Inplace(actBufB, 0, 8, eps);
  for (let i: i32 = 0; i < 8 * IMG_HW; i++) {
    unchecked((actRef[i] = actBufB[i]));
  }
  fillSyntheticInput(0, 4);
  conv2d3x3(actBufA, actBufB, weightsFolded, biasFolded, 0, 0, 4, 8, true);
  let maxFoldDiff: f32 = 0.0;
  for (let i: i32 = 0; i < 8 * IMG_HW; i++) {
    const d = Mathf.abs(unchecked(actRef[i]) - unchecked(actBufB[i]));
    if (d > maxFoldDiff) maxFoldDiff = d;
  }
  if (maxFoldDiff > 1e-4) {
    return 0xDEAD0002;
  }

  // Calibrate activation clipping thresholds per layer via KL-divergence over 6 calibration inputs
  const calibSamples: i32 = 6;
  const maxRanges = StaticArray.fromArray<f64>([4.5, 6.0, 6.0, 6.0]);

  // Boundary 0: input activations; Boundaries 1..3: outputs of layers 0..2
  for (let boundary: i32 = 0; boundary <= NUM_LAYERS; boundary++) {
    resetHistogram();
    const maxR = unchecked(maxRanges[boundary]);

    for (let s: i32 = 0; s < calibSamples; s++) {
      fillSyntheticInput(s + 1, 4);
      if (boundary == 0) {
        accumulateHistogram(actBufA, 4 * IMG_HW, maxR);
        continue;
      }
      // Run folded layers up to boundary
      for (let l: i32 = 0; l < boundary; l++) {
        const inC = unchecked(layerInCh[l]);
        const outC = unchecked(layerOutCh[l]);
        const src = (l & 1) == 0 ? actBufA : actBufB;
        const dst = (l & 1) == 0 ? actBufB : actBufA;
        conv2d3x3(
          src,
          dst,
          weightsFolded,
          biasFolded,
          unchecked(layerWOff[l]),
          unchecked(layerChOff[l]),
          inC,
          outC,
          true
        );
      }
      const outLen = unchecked(layerOutCh[boundary - 1]) * IMG_HW;
      const outBuf = ((boundary - 1) & 1) == 0 ? actBufB : actBufA;
      accumulateHistogram(outBuf, outLen, maxR);
    }

    const optBin = findOptimalKLThresholdBin();
    unchecked((actOptBins[boundary] = optBin));
    const thresh = (<f64>optBin / <f64>HIST_BINS) * maxR;
    unchecked((actScales[boundary] = <f32>(thresh / 127.0)));
  }

  // Quantize folded Conv weights per output channel
  for (let l: i32 = 0; l < NUM_LAYERS; l++) {
    quantizeFoldedWeights(
      unchecked(layerInCh[l]),
      unchecked(layerOutCh[l]),
      unchecked(layerWOff[l]),
      unchecked(layerChOff[l])
    );
  }

  // Run int8 quantized inference vs float32 folded inference on 3 test inputs
  let h: u64 = 0xcbf29ce484222325;
  for (let l: i32 = 0; l <= NUM_LAYERS; l++) {
    h = mix64(h, <u64>unchecked(actOptBins[l]));
    h = mix64(h, <u64>reinterpret<u32>(unchecked(actScales[l])));
  }
  for (let c: i32 = 0; c < TOTAL_OUT_CH; c++) {
    h = mix64(h, <u64>reinterpret<u32>(unchecked(weightScales[c])));
    h = mix64(h, <u64>reinterpret<u32>(unchecked(biasFolded[c])));
  }

  let totalSqErr: f64 = 0.0;
  let totalSqSig: f64 = 0.0;

  for (let t: i32 = 0; t < 3; t++) {
    // Float32 folded pipeline
    fillSyntheticInput(t + 20, 4);
    quantizeBufferF32ToI8(actBufA, actQ, 4 * IMG_HW, unchecked(actScales[0]));

    for (let l: i32 = 0; l < NUM_LAYERS; l++) {
      const src = (l & 1) == 0 ? actBufA : actBufB;
      const dst = (l & 1) == 0 ? actBufB : actBufA;
      conv2d3x3(
        src,
        dst,
        weightsFolded,
        biasFolded,
        unchecked(layerWOff[l]),
        unchecked(layerChOff[l]),
        unchecked(layerInCh[l]),
        unchecked(layerOutCh[l]),
        true
      );
    }

    // Int8 quantized pipeline
    for (let l: i32 = 0; l < NUM_LAYERS; l++) {
      const srcQ = (l & 1) == 0 ? actQ : actQOut;
      const dstQ = (l & 1) == 0 ? actQOut : actQ;
      conv2d3x3Int8ReLU6(
        srcQ,
        dstQ,
        biasFolded,
        unchecked(layerWOff[l]),
        unchecked(layerChOff[l]),
        unchecked(layerInCh[l]),
        unchecked(layerOutCh[l]),
        unchecked(actScales[l]),
        unchecked(actScales[l + 1])
      );
    }

    const finalLen = 8 * IMG_HW;
    const fpOut = actBufB; // NUM_LAYERS=3, last l=2 -> dst=actBufB
    const qOut = actQOut;
    const qScale = unchecked(actScales[NUM_LAYERS]);

    for (let i: i32 = 0; i < finalLen; i++) {
      const fv = <f64>unchecked(fpOut[i]);
      const qv = <f64>(<f32>unchecked(qOut[i]) * qScale);
      const diff = fv - qv;
      totalSqErr += diff * diff;
      totalSqSig += fv * fv;
      h = mix64(h, <u64>(<i32>unchecked(qOut[i]) & 0xff));
    }
  }

  // Ensure quantization preserves signal well (SNR > 10x)
  if (!(totalSqSig > totalSqErr * 10.0)) {
    return 0xDEAD0003;
  }

  return h;
}
