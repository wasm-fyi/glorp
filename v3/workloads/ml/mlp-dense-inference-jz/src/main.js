// 3-layer dense MLP forward inference (64 -> 48 -> 32 -> 16) with LayerNorm, ReLU, and Softmax.
const BATCH = 32;
const D0 = 64;
const D1 = 48;
const D2 = 32;
const D3 = 16;

const w1 = new Float64Array(D0 * D1);
const b1 = new Float64Array(D1);
const w2 = new Float64Array(D1 * D2);
const b2 = new Float64Array(D2);
const w3 = new Float64Array(D2 * D3);
const b3 = new Float64Array(D3);

const xIn = new Float64Array(D0);
const h1 = new Float64Array(D1);
const h2 = new Float64Array(D2);
const logits = new Float64Array(D3);
const probs = new Float64Array(D3);

function initWeights() {
  let rng = 0x6c8e9cf5 >>> 0;
  for (let i = 0; i < D0 * D1; i++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    w1[i] = (((rng >>> 8) / 16777216.0) - 0.5) * 0.25;
  }
  for (let i = 0; i < D1; i++) b1[i] = ((i % 7) - 3) * 0.04;
  for (let i = 0; i < D1 * D2; i++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    w2[i] = (((rng >>> 8) / 16777216.0) - 0.5) * 0.28;
  }
  for (let i = 0; i < D2; i++) b2[i] = ((i % 5) - 2) * 0.05;
  for (let i = 0; i < D2 * D3; i++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    w3[i] = (((rng >>> 8) / 16777216.0) - 0.5) * 0.35;
  }
  for (let i = 0; i < D3; i++) b3[i] = ((i % 4) - 1.5) * 0.06;
}

function layerNormRelu(vec, len) {
  let mean = 0.0;
  for (let i = 0; i < len; i++) mean += vec[i];
  mean /= len;
  let vari = 0.0;
  for (let i = 0; i < len; i++) {
    const d = vec[i] - mean;
    vari += d * d;
  }
  const invStd = 1.0 / Math.sqrt(vari / len + 1e-5);
  for (let i = 0; i < len; i++) {
    const z = (vec[i] - mean) * invStd;
    vec[i] = z > 0.0 ? z : 0.0;
  }
}

function __workloadChecksum() {
  initWeights();
  let hash = 2166136261 >>> 0;

  for (let sample = 0; sample < BATCH; sample++) {
    let srng = (0x10203040 + Math.imul(sample + 1, 0x9e3779b9)) >>> 0;
    for (let i = 0; i < D0; i++) {
      srng = (Math.imul(srng, 1664525) + 1013904223) >>> 0;
      xIn[i] = ((srng >>> 8) / 16777216.0) * 2.0 - 1.0;
    }

    // Layer 1: D0 -> D1
    for (let j = 0; j < D1; j++) {
      let acc = b1[j];
      const off = j * D0;
      for (let i = 0; i < D0; i++) acc += xIn[i] * w1[off + i];
      h1[j] = acc;
    }
    layerNormRelu(h1, D1);

    // Layer 2: D1 -> D2
    for (let j = 0; j < D2; j++) {
      let acc = b2[j];
      const off = j * D1;
      for (let i = 0; i < D1; i++) acc += h1[i] * w2[off + i];
      h2[j] = acc;
    }
    layerNormRelu(h2, D2);

    // Layer 3: D2 -> D3 + Softmax
    let maxL = -1e30;
    for (let j = 0; j < D3; j++) {
      let acc = b3[j];
      const off = j * D2;
      for (let i = 0; i < D2; i++) acc += h2[i] * w3[off + i];
      logits[j] = acc;
      if (acc > maxL) maxL = acc;
    }

    let sumExp = 0.0;
    for (let j = 0; j < D3; j++) {
      const e = Math.exp(logits[j] - maxL);
      probs[j] = e;
      sumExp += e;
    }

    let argMax = 0;
    let bestP = -1.0;
    for (let j = 0; j < D3; j++) {
      const p = probs[j] / sumExp;
      if (p > bestP) {
        bestP = p;
        argMax = j;
      }
      const q = Math.floor(p * 10000.0) | 0;
      hash = Math.imul(hash ^ q, 16777619) >>> 0;
    }
    hash = Math.imul(hash ^ argMax, 16777619) >>> 0;
  }

  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
