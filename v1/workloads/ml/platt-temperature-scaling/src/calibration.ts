import { log1pExp, sigmoid } from "./math";

export const NUM_SAMPLES: i32 = 512;
export const NUM_CLASSES: i32 = 10;
export const NUM_BINS: i32 = 15;

export const LOGITS_PTR = memory.data(NUM_SAMPLES * NUM_CLASSES * 8);
export const LABELS_PTR = memory.data(NUM_SAMPLES * 4);
export const PROBS_PTR = memory.data(NUM_SAMPLES * NUM_CLASSES * 8);

export const BIN_SCORES_PTR = memory.data(NUM_SAMPLES * 8);
export const BIN_LABELS_PTR = memory.data(NUM_SAMPLES * 4);
export const BIN_TARGETS_PTR = memory.data(NUM_SAMPLES * 8);

const BIN_CONF_PTR = memory.data(NUM_BINS * 8);
const BIN_ACC_PTR = memory.data(NUM_BINS * 8);
const BIN_CNT_PTR = memory.data(NUM_BINS * 4);

/* Static result slots (0..4 for Temp, 5..11 for Platt) + scratch slots (12..15) */
const RES_PTR = memory.data(16 * 8);

export const RES_TEMP: i32 = 0;
export const RES_TEMP_NLL_BEFORE: i32 = 1;
export const RES_TEMP_NLL_AFTER: i32 = 2;
export const RES_TEMP_ECE_BEFORE: i32 = 3;
export const RES_TEMP_ECE_AFTER: i32 = 4;

export const RES_PLATT_A: i32 = 5;
export const RES_PLATT_B: i32 = 6;
export const RES_PLATT_NLL_BEFORE: i32 = 7;
export const RES_PLATT_NLL_AFTER: i32 = 8;
export const RES_PLATT_ECE_BEFORE: i32 = 9;
export const RES_PLATT_ECE_AFTER: i32 = 10;
export const RES_PLATT_GRAD_NORM: i32 = 11;

const SCRATCH_G: i32 = 12;
const SCRATCH_H: i32 = 13;
const SCRATCH_NLL: i32 = 14;
const SCRATCH_ECE: i32 = 15;

@inline
export function getResult(slot: i32): f64 {
  return load<f64>(RES_PTR + (<usize>slot << 3));
}

@inline
function setResult(slot: i32, v: f64): void {
  store<f64>(RES_PTR + (<usize>slot << 3), v);
}

function evalTempNLLAndGrad(invT: f64): f64 {
  let nll: f64 = 0.0;
  let g: f64 = 0.0;
  let h: f64 = 0.0;

  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    const rowOff: usize = (<usize>i * <usize>NUM_CLASSES) << 3;
    const y: i32 = load<i32>(LABELS_PTR + (<usize>i << 2));

    let maxScaled: f64 = load<f64>(LOGITS_PTR + rowOff) * invT;
    for (let c: i32 = 1; c < NUM_CLASSES; c++) {
      const v: f64 = load<f64>(LOGITS_PTR + rowOff + (<usize>c << 3)) * invT;
      if (v > maxScaled) maxScaled = v;
    }

    let sumExp: f64 = 0.0;
    let sumZExp: f64 = 0.0;
    let sumZ2Exp: f64 = 0.0;
    for (let c: i32 = 0; c < NUM_CLASSES; c++) {
      const z: f64 = load<f64>(LOGITS_PTR + rowOff + (<usize>c << 3));
      const e: f64 = Math.exp(z * invT - maxScaled);
      sumExp += e;
      sumZExp += z * e;
      sumZ2Exp += z * z * e;
    }

    const zy: f64 = load<f64>(LOGITS_PTR + rowOff + (<usize>y << 3));
    nll += maxScaled + Math.log(sumExp) - zy * invT;

    const ez: f64 = sumZExp / sumExp;
    const ez2: f64 = sumZ2Exp / sumExp;
    g += ez - zy;
    h += ez2 - ez * ez;
  }

  const invN: f64 = 1.0 / <f64>NUM_SAMPLES;
  setResult(SCRATCH_G, g * invN);
  setResult(SCRATCH_H, h * invN);
  return nll * invN;
}

export function computeMulticlassMetrics(invT: f64): void {
  for (let b: i32 = 0; b < NUM_BINS; b++) {
    store<f64>(BIN_CONF_PTR + (<usize>b << 3), 0.0);
    store<f64>(BIN_ACC_PTR + (<usize>b << 3), 0.0);
    store<i32>(BIN_CNT_PTR + (<usize>b << 2), 0);
  }

  let nll: f64 = 0.0;
  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    const rowOff: usize = (<usize>i * <usize>NUM_CLASSES) << 3;
    const y: i32 = load<i32>(LABELS_PTR + (<usize>i << 2));

    let maxScaled: f64 = load<f64>(LOGITS_PTR + rowOff) * invT;
    for (let c: i32 = 1; c < NUM_CLASSES; c++) {
      const v: f64 = load<f64>(LOGITS_PTR + rowOff + (<usize>c << 3)) * invT;
      if (v > maxScaled) maxScaled = v;
    }

    let sumExp: f64 = 0.0;
    for (let c: i32 = 0; c < NUM_CLASSES; c++) {
      const z: f64 = load<f64>(LOGITS_PTR + rowOff + (<usize>c << 3));
      const e: f64 = Math.exp(z * invT - maxScaled);
      store<f64>(PROBS_PTR + rowOff + (<usize>c << 3), e);
      sumExp += e;
    }

    const invSum: f64 = 1.0 / sumExp;
    let bestC: i32 = 0;
    let bestP: f64 = -1.0;
    for (let c: i32 = 0; c < NUM_CLASSES; c++) {
      const p: f64 = load<f64>(PROBS_PTR + rowOff + (<usize>c << 3)) * invSum;
      store<f64>(PROBS_PTR + rowOff + (<usize>c << 3), p);
      if (p > bestP) {
        bestP = p;
        bestC = c;
      }
    }

    const py: f64 = load<f64>(PROBS_PTR + rowOff + (<usize>y << 3));
    nll -= Math.log(py > 1e-15 ? py : 1e-15);

    let bin: i32 = <i32>(bestP * <f64>NUM_BINS);
    if (bin >= NUM_BINS) bin = NUM_BINS - 1;
    if (bin < 0) bin = 0;
    store<f64>(BIN_CONF_PTR + (<usize>bin << 3), load<f64>(BIN_CONF_PTR + (<usize>bin << 3)) + bestP);
    if (bestC == y) {
      store<f64>(BIN_ACC_PTR + (<usize>bin << 3), load<f64>(BIN_ACC_PTR + (<usize>bin << 3)) + 1.0);
    }
    store<i32>(BIN_CNT_PTR + (<usize>bin << 2), load<i32>(BIN_CNT_PTR + (<usize>bin << 2)) + 1);
  }

  let ece: f64 = 0.0;
  for (let b: i32 = 0; b < NUM_BINS; b++) {
    const cnt: i32 = load<i32>(BIN_CNT_PTR + (<usize>b << 2));
    if (cnt > 0) {
      const conf: f64 = load<f64>(BIN_CONF_PTR + (<usize>b << 3));
      const acc: f64 = load<f64>(BIN_ACC_PTR + (<usize>b << 3));
      ece += Math.abs(acc - conf);
    }
  }

  setResult(SCRATCH_NLL, nll / <f64>NUM_SAMPLES);
  setResult(SCRATCH_ECE, ece / <f64>NUM_SAMPLES);
}

export function fitTemperatureScaling(): void {
  computeMulticlassMetrics(1.0);
  setResult(RES_TEMP_NLL_BEFORE, getResult(SCRATCH_NLL));
  setResult(RES_TEMP_ECE_BEFORE, getResult(SCRATCH_ECE));

  /* Optimize over beta = 1 / T > 0 using damped Newton + Armijo backtracking */
  let invT: f64 = 1.0;
  for (let iter: i32 = 0; iter < 40; iter++) {
    const f0: f64 = evalTempNLLAndGrad(invT);
    const g: f64 = getResult(SCRATCH_G);
    const h: f64 = getResult(SCRATCH_H);
    if (Math.abs(g) < 1e-10) break;

    const hess: f64 = h > 1e-8 ? h : 1e-8;
    let step: f64 = -g / hess;
    if (invT + step <= 0.02) {
      step = 0.5 * (0.02 - invT);
    }

    let alpha: f64 = 1.0;
    for (let ls: i32 = 0; ls < 16; ls++) {
      const cand: f64 = invT + alpha * step;
      if (cand > 0.01) {
        const fc: f64 = evalTempNLLAndGrad(cand);
        if (fc <= f0 + 1e-4 * alpha * g * step) {
          invT = cand;
          break;
        }
      }
      alpha *= 0.5;
    }
  }

  setResult(RES_TEMP, 1.0 / invT);
  computeMulticlassMetrics(invT);
  setResult(RES_TEMP_NLL_AFTER, getResult(SCRATCH_NLL));
  setResult(RES_TEMP_ECE_AFTER, getResult(SCRATCH_ECE));
}

function evalPlattObj(a: f64, b: f64): f64 {
  let obj: f64 = 0.0;
  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    const f: f64 = load<f64>(BIN_SCORES_PTR + (<usize>i << 3));
    const t: f64 = load<f64>(BIN_TARGETS_PTR + (<usize>i << 3));
    const fApB: f64 = f * a + b;
    if (fApB >= 0.0) {
      obj += t * fApB + log1pExp(-fApB);
    } else {
      obj += (t - 1.0) * fApB + log1pExp(fApB);
    }
  }
  return obj;
}

function computeBinaryECE(a: f64, b: f64): void {
  for (let bin: i32 = 0; bin < NUM_BINS; bin++) {
    store<f64>(BIN_CONF_PTR + (<usize>bin << 3), 0.0);
    store<f64>(BIN_ACC_PTR + (<usize>bin << 3), 0.0);
    store<i32>(BIN_CNT_PTR + (<usize>bin << 2), 0);
  }

  let nll: f64 = 0.0;
  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    const f: f64 = load<f64>(BIN_SCORES_PTR + (<usize>i << 3));
    const y: i32 = load<i32>(BIN_LABELS_PTR + (<usize>i << 2));
    const p: f64 = sigmoid(-(a * f + b));
    const pc: f64 = p > 1e-15 ? (p < 1.0 - 1e-15 ? p : 1.0 - 1e-15) : 1e-15;
    if (y == 1) {
      nll -= Math.log(pc);
    } else {
      nll -= Math.log(1.0 - pc);
    }

    const conf: f64 = p >= 0.5 ? p : 1.0 - p;
    const correct: f64 = ((p >= 0.5 ? 1 : 0) == y) ? 1.0 : 0.0;
    let bin: i32 = <i32>(conf * <f64>NUM_BINS);
    if (bin >= NUM_BINS) bin = NUM_BINS - 1;
    if (bin < 0) bin = 0;
    store<f64>(BIN_CONF_PTR + (<usize>bin << 3), load<f64>(BIN_CONF_PTR + (<usize>bin << 3)) + conf);
    store<f64>(BIN_ACC_PTR + (<usize>bin << 3), load<f64>(BIN_ACC_PTR + (<usize>bin << 3)) + correct);
    store<i32>(BIN_CNT_PTR + (<usize>bin << 2), load<i32>(BIN_CNT_PTR + (<usize>bin << 2)) + 1);
  }

  let ece: f64 = 0.0;
  for (let bin: i32 = 0; bin < NUM_BINS; bin++) {
    const cnt: i32 = load<i32>(BIN_CNT_PTR + (<usize>bin << 2));
    if (cnt > 0) {
      const conf: f64 = load<f64>(BIN_CONF_PTR + (<usize>bin << 3));
      const acc: f64 = load<f64>(BIN_ACC_PTR + (<usize>bin << 3));
      ece += Math.abs(acc - conf);
    }
  }

  setResult(SCRATCH_NLL, nll / <f64>NUM_SAMPLES);
  setResult(SCRATCH_ECE, ece / <f64>NUM_SAMPLES);
}

export function fitPlattScaling(): void {
  computeBinaryECE(-1.0, 0.0);
  setResult(RES_PLATT_NLL_BEFORE, getResult(SCRATCH_NLL));
  setResult(RES_PLATT_ECE_BEFORE, getResult(SCRATCH_ECE));

  /* Lin, Lin & Weng (2007) Bayesian smoothed targets */
  let prior1: i32 = 0;
  let prior0: i32 = 0;
  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    if (load<i32>(BIN_LABELS_PTR + (<usize>i << 2)) > 0) prior1++;
    else prior0++;
  }
  const hiTarget: f64 = (<f64>prior1 + 1.0) / (<f64>prior1 + 2.0);
  const loTarget: f64 = 1.0 / (<f64>prior0 + 2.0);
  for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
    const y: i32 = load<i32>(BIN_LABELS_PTR + (<usize>i << 2));
    store<f64>(BIN_TARGETS_PTR + (<usize>i << 3), y > 0 ? hiTarget : loTarget);
  }

  /* 2D damped Newton solver (Levenberg-Marquardt Hessian damping) */
  let a: f64 = 0.0;
  let b: f64 = Math.log((<f64>prior0 + 1.0) / (<f64>prior1 + 1.0));
  let fval: f64 = evalPlattObj(a, b);
  let sigma: f64 = 1e-12;
  let gA: f64 = 0.0;
  let gB: f64 = 0.0;

  for (let iter: i32 = 0; iter < 100; iter++) {
    let h11: f64 = sigma;
    let h22: f64 = sigma;
    let h21: f64 = 0.0;
    gA = 0.0;
    gB = 0.0;

    for (let i: i32 = 0; i < NUM_SAMPLES; i++) {
      const f: f64 = load<f64>(BIN_SCORES_PTR + (<usize>i << 3));
      const t: f64 = load<f64>(BIN_TARGETS_PTR + (<usize>i << 3));
      const fApB: f64 = f * a + b;
      const p: f64 = sigmoid(-fApB);
      const q: f64 = 1.0 - p;
      const d2: f64 = p * q;
      h11 += f * f * d2;
      h22 += d2;
      h21 += f * d2;
      const d1: f64 = t - p;
      gA += f * d1;
      gB += d1;
    }

    if (Math.abs(gA) < 1e-7 && Math.abs(gB) < 1e-7) break;

    const det: f64 = h11 * h22 - h21 * h21;
    const dA: f64 = -(h22 * gA - h21 * gB) / det;
    const dB: f64 = -(-h21 * gA + h11 * gB) / det;
    const gd: f64 = gA * dA + gB * dB;

    let stepSize: f64 = 1.0;
    let accepted: bool = false;
    while (stepSize >= 1e-10) {
      const newA: f64 = a + stepSize * dA;
      const newB: f64 = b + stepSize * dB;
      const newF: f64 = evalPlattObj(newA, newB);
      if (newF < fval + 1e-4 * stepSize * gd) {
        a = newA;
        b = newB;
        fval = newF;
        accepted = true;
        break;
      }
      stepSize *= 0.5;
    }
    if (!accepted) {
      sigma *= 10.0;
    }
  }

  setResult(RES_PLATT_A, a);
  setResult(RES_PLATT_B, b);
  setResult(RES_PLATT_GRAD_NORM, Math.abs(gA) + Math.abs(gB));
  computeBinaryECE(a, b);
  setResult(RES_PLATT_NLL_AFTER, getResult(SCRATCH_NLL));
  setResult(RES_PLATT_ECE_AFTER, getResult(SCRATCH_ECE));
}
