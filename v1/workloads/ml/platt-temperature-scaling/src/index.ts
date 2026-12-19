import {
  BIN_LABELS_PTR,
  BIN_SCORES_PTR,
  LABELS_PTR,
  LOGITS_PTR,
  NUM_CLASSES,
  NUM_SAMPLES,
  PROBS_PTR,
  RES_PLATT_A,
  RES_PLATT_B,
  RES_PLATT_ECE_AFTER,
  RES_PLATT_ECE_BEFORE,
  RES_PLATT_GRAD_NORM,
  RES_PLATT_NLL_AFTER,
  RES_PLATT_NLL_BEFORE,
  RES_TEMP,
  RES_TEMP_ECE_AFTER,
  RES_TEMP_ECE_BEFORE,
  RES_TEMP_NLL_AFTER,
  RES_TEMP_NLL_BEFORE,
  fitPlattScaling,
  fitTemperatureScaling,
  getResult,
} from "./calibration";
import { fnv1a64f64, fnv1a64u32, sigmoid } from "./math";

const RNG_PTR = memory.data(8);
const TMP_LOGITS_PTR = memory.data(NUM_CLASSES * 8);

function splitmix64(): u64 {
  let z: u64 = load<u64>(RNG_PTR) + 0x9e3779b97f4a7c15;
  store<u64>(RNG_PTR, z);
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
function nextUniform(): f64 {
  return <f64>(splitmix64() & 0xffffffff) / 4294967296.0;
}

function synthesizeCalibrationData(): void {
  store<u64>(RNG_PTR, 0x7e1e3c5a9b0d2f41);

  /* 1. Multi-class overconfident logits (true temperature ~ 2.4) */
  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    const rowOff: usize = (<usize>i * <usize>NUM_CLASSES) << 3;
    const trueClass: i32 = i % NUM_CLASSES;

    let maxLogit: f64 = -1e9;
    let sumExp: f64 = 0.0;
    for (let c: i32 = 0; c < NUM_CLASSES; c++) {
      const base: f64 = c == trueClass ? 1.45 : -0.25;
      const noise: f64 = (nextUniform() - 0.5) * 1.35;
      const v: f64 = base + noise;
      store<f64>(TMP_LOGITS_PTR + (<usize>c << 3), v);
      if (v > maxLogit) maxLogit = v;
    }

    for (let c: i32 = 0; c < NUM_CLASSES; c++) {
      sumExp += Math.exp(load<f64>(TMP_LOGITS_PTR + (<usize>c << 3)) - maxLogit);
    }

    const u: f64 = nextUniform();
    let cdf: f64 = 0.0;
    let sampledY: i32 = NUM_CLASSES - 1;
    for (let c: i32 = 0; c < NUM_CLASSES; c++) {
      cdf += Math.exp(load<f64>(TMP_LOGITS_PTR + (<usize>c << 3)) - maxLogit) / sumExp;
      if (u < cdf) {
        sampledY = c;
        break;
      }
    }
    store<i32>(LABELS_PTR + (<usize>i << 2), sampledY);
    for (let c: i32 = 0; c < NUM_CLASSES; c++) {
      store<f64>(LOGITS_PTR + rowOff + (<usize>c << 3), load<f64>(TMP_LOGITS_PTR + (<usize>c << 3)) * 2.4);
    }
  }

  /* 2. Binary SVM decision margins with uncalibrated shift & scale */
  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    const f: f64 = (nextUniform() - 0.5) * 6.0;
    const trueP: f64 = sigmoid(1.35 * f - 0.65);
    const y: i32 = nextUniform() < trueP ? 1 : 0;
    store<f64>(BIN_SCORES_PTR + (<usize>i << 3), f);
    store<i32>(BIN_LABELS_PTR + (<usize>i << 2), y);
  }
}

export function benchmark(): u64 {
  synthesizeCalibrationData();

  fitTemperatureScaling();

  const temp = getResult(RES_TEMP);
  const tNllBefore = getResult(RES_TEMP_NLL_BEFORE);
  const tNllAfter = getResult(RES_TEMP_NLL_AFTER);
  const tEceBefore = getResult(RES_TEMP_ECE_BEFORE);
  const tEceAfter = getResult(RES_TEMP_ECE_AFTER);

  if (temp < 1.5 || temp > 4.0) return 0xdead0001;
  if (!(tNllAfter < tNllBefore)) return 0xdead0002;
  if (!(tEceAfter < tEceBefore)) return 0xdead0003;

  fitPlattScaling();

  const pA = getResult(RES_PLATT_A);
  const pB = getResult(RES_PLATT_B);
  const pNllBefore = getResult(RES_PLATT_NLL_BEFORE);
  const pNllAfter = getResult(RES_PLATT_NLL_AFTER);
  const pEceBefore = getResult(RES_PLATT_ECE_BEFORE);
  const pEceAfter = getResult(RES_PLATT_ECE_AFTER);
  const pGrad = getResult(RES_PLATT_GRAD_NORM);

  if (pGrad > 1e-4) return 0xdead0004;
  if (!(pNllAfter < pNllBefore)) return 0xdead0005;
  if (!(pEceAfter < pEceBefore)) return 0xdead0006;

  let h: u64 = 14695981039346656037;
  h = fnv1a64f64(h, temp, 1048576.0);
  h = fnv1a64f64(h, tNllAfter, 1048576.0);
  h = fnv1a64f64(h, tEceAfter, 1048576.0);
  h = fnv1a64f64(h, pA, 1048576.0);
  h = fnv1a64f64(h, pB, 1048576.0);
  h = fnv1a64f64(h, pNllAfter, 1048576.0);
  h = fnv1a64f64(h, pEceAfter, 1048576.0);

  for (let i: i32 = 0; i < 64; i++) {
    const p: f64 = load<f64>(PROBS_PTR + (<usize>(i * NUM_CLASSES) << 3));
    h = fnv1a64f64(h, p, 1048576.0);
  }
  h = fnv1a64u32(h, <u32>NUM_SAMPLES);
  return h;
}
