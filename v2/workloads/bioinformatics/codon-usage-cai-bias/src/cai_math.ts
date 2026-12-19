import { getAADegeneracy, getCodonAA, NUM_AA, NUM_CODONS, AA_STOP } from "./codon_table";

// Static aligned buffers (stub runtime, zero dynamic leaks)
export const CODON_COUNTS_PTR: usize = memory.data(NUM_CODONS * 4); // i32[64]
export const REF_COUNTS_PTR: usize = memory.data(NUM_CODONS * 4);   // i32[64]
export const REF_WEIGHTS_PTR: usize = memory.data(NUM_CODONS * 4);  // f32[64]
export const RSCU_PTR: usize = memory.data(NUM_CODONS * 4);         // f32[64]
export const AA_TOTALS_PTR: usize = memory.data(NUM_AA * 4);        // i32[20]
export const QUANT_OUT_PTR: usize = memory.data(16);                // i32[4]

@inline
export function lnPure(xIn: f64): f64 {
  if (xIn <= 1e-12) return -27.631021115928548;
  let x = xIn;
  let exp2: i32 = 0;
  while (x >= 2.0) {
    x *= 0.5;
    exp2++;
  }
  while (x < 1.0) {
    x *= 2.0;
    exp2--;
  }
  const y = (x - 1.0) / (x + 1.0);
  const y2 = y * y;
  const lnx = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 * (1.0 / 9.0 + y2 / 11.0)))));
  return lnx + <f64>exp2 * 0.6931471805599453;
}

@inline
export function expPure(xIn: f64): f64 {
  let x = xIn;
  if (x < -50.0) return 0.0;
  if (x > 50.0) x = 50.0;
  const LN2: f64 = 0.6931471805599453;
  const INV_LN2: f64 = 1.4426950408889634;
  let k: i32 = <i32>(x * INV_LN2);
  if (x < 0.0) k--;
  const r = x - <f64>k * LN2;
  const er = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r / 720.0)))));
  let scale: f64 = 1.0;
  while (k > 0) { scale *= 2.0; k--; }
  while (k < 0) { scale *= 0.5; k++; }
  return er * scale;
}

/// Scans ASCII DNA buffer using SIMD128 equality masks to compute total G/C count
/// while tallying 64-codon counts over the CDS reading frame.
export function tallyCodonsAndGcSimd(seqPtr: usize, numBases: i32, countsPtr: usize): i32 {
  const zero = i32x4.splat(0);
  for (let i: i32 = 0; i < NUM_CODONS; i += 4) {
    v128.store(countsPtr + (<usize>i << 2), zero);
  }

  // SIMD128 GC base counting across 16-byte lanes
  const vG = i8x16.splat(71); // 'G'
  const vC = i8x16.splat(67); // 'C'
  let gcTotal: i32 = 0;
  let i: i32 = 0;
  for (; i + 16 <= numBases; i += 16) {
    const v = v128.load(seqPtr + <usize>i);
    const maskG = i8x16.bitmask(i8x16.eq(v, vG));
    const maskC = i8x16.bitmask(i8x16.eq(v, vC));
    gcTotal += popcnt<i32>(maskG) + popcnt<i32>(maskC);
  }
  for (; i < numBases; i++) {
    const ch = load<u8>(seqPtr + <usize>i);
    if (ch == 71 || ch == 67) gcTotal++;
  }

  // Pack triplets into 6-bit codon indices (A=0, C=1, G=2, T=3)
  const numCodons = numBases / 3;
  for (let c: i32 = 0; c < numCodons; c++) {
    const baseOff = seqPtr + <usize>(c * 3);
    const b0 = encodeBase(load<u8>(baseOff));
    const b1 = encodeBase(load<u8>(baseOff + 1));
    const b2 = encodeBase(load<u8>(baseOff + 2));
    if (b0 >= 0 && b1 >= 0 && b2 >= 0) {
      const idx = (b0 << 4) | (b1 << 2) | b2;
      const p = countsPtr + (<usize>idx << 2);
      store<i32>(p, load<i32>(p) + 1);
    }
  }
  return gcTotal;
}

@inline
function encodeBase(ch: u8): i32 {
  if (ch == 65) return 0; // A
  if (ch == 67) return 1; // C
  if (ch == 71) return 2; // G
  if (ch == 84) return 3; // T
  return -1;
}

/// Computes RSCU for all 64 codons from countsPtr and stores into outRscuPtr.
export function computeRscu(countsPtr: usize, outRscuPtr: usize): void {
  const zero = i32x4.splat(0);
  for (let aa: i32 = 0; aa < NUM_AA; aa += 4) {
    v128.store(AA_TOTALS_PTR + (<usize>aa << 2), zero);
  }

  for (let c: i32 = 0; c < NUM_CODONS; c++) {
    const aa = getCodonAA(c);
    if (aa < <i32>AA_STOP) {
      const cnt = load<i32>(countsPtr + (<usize>c << 2));
      const ap = AA_TOTALS_PTR + (<usize>aa << 2);
      store<i32>(ap, load<i32>(ap) + cnt);
    }
  }

  for (let c: i32 = 0; c < NUM_CODONS; c++) {
    const aa = getCodonAA(c);
    if (aa >= <i32>AA_STOP) {
      store<f32>(outRscuPtr + (<usize>c << 2), 0.0);
      continue;
    }
    const deg = <f32>getAADegeneracy(aa);
    const tot = <f32>load<i32>(AA_TOTALS_PTR + (<usize>aa << 2));
    const cnt = <f32>load<i32>(countsPtr + (<usize>c << 2));
    const rscu: f32 = tot > 0.0 ? (cnt * deg) / tot : 0.0;
    store<f32>(outRscuPtr + (<usize>c << 2), rscu);
  }
}

/// Builds reference relative-adaptiveness weights w_c = RSCU_c / max_c'(RSCU_c')
/// with Sharp & Li pseudocount smoothing (0.5) for unseen reference codons.
export function buildReferenceWeights(refSeqPtr: usize, refBases: i32): void {
  tallyCodonsAndGcSimd(refSeqPtr, refBases, REF_COUNTS_PTR);
  computeRscu(REF_COUNTS_PTR, RSCU_PTR);

  let maxPerAa = memory.data(NUM_AA * 4);
  for (let aa: i32 = 0; aa < NUM_AA; aa++) {
    store<f32>(maxPerAa + (<usize>aa << 2), 1e-6);
  }
  for (let c: i32 = 0; c < NUM_CODONS; c++) {
    const aa = getCodonAA(c);
    if (aa < <i32>AA_STOP) {
      const r = load<f32>(RSCU_PTR + (<usize>c << 2));
      const mp = maxPerAa + (<usize>aa << 2);
      if (r > load<f32>(mp)) store<f32>(mp, r);
    }
  }
  for (let c: i32 = 0; c < NUM_CODONS; c++) {
    const aa = getCodonAA(c);
    if (aa >= <i32>AA_STOP) {
      store<f32>(REF_WEIGHTS_PTR + (<usize>c << 2), 1.0);
      continue;
    }
    const r = load<f32>(RSCU_PTR + (<usize>c << 2));
    const mx = load<f32>(maxPerAa + (<usize>aa << 2));
    let w: f32 = r / mx;
    if (w < 0.02) w = 0.02;
    store<f32>(REF_WEIGHTS_PTR + (<usize>c << 2), w);
  }
}

/// Computes CAI geometric mean and Wright's Effective Number of Codons (ENC)
/// plus GC3s for a CDS sequence, quantizing via Wasm2 trunc_sat_f32x4_s.
export function analyzeCdsBias(seqPtr: usize, numBases: i32): void {
  const gcTotal = tallyCodonsAndGcSimd(seqPtr, numBases, CODON_COUNTS_PTR);
  computeRscu(CODON_COUNTS_PTR, RSCU_PTR);

  // 1. CAI = exp((1 / L_eff) * sum ln(w_c)) excluding Met, Trp, and Stop
  let sumLnW: f64 = 0.0;
  let effCodons: i32 = 0;
  let gc3Count: i32 = 0;
  let totalCodons: i32 = 0;

  for (let c: i32 = 0; c < NUM_CODONS; c++) {
    const cnt = load<i32>(CODON_COUNTS_PTR + (<usize>c << 2));
    if (cnt == 0) continue;
    totalCodons += cnt;
    const thirdBase = c & 3;
    if (thirdBase == 1 || thirdBase == 2) gc3Count += cnt; // C or G at 3rd position

    const aa = getCodonAA(c);
    if (aa < <i32>AA_STOP && getAADegeneracy(aa) > 1) {
      const w = <f64>load<f32>(REF_WEIGHTS_PTR + (<usize>c << 2));
      sumLnW += <f64>cnt * lnPure(w);
      effCodons += cnt;
    }
  }
  const cai: f32 = effCodons > 0 ? <f32>expPure(sumLnW / <f64>effCodons) : 0.0;

  // 2. Wright's Effective Number of Codons (ENC)
  let sumF2: f64 = 0.0; let cntF2: i32 = 0;
  let sumF3: f64 = 0.0; let cntF3: i32 = 0;
  let sumF4: f64 = 0.0; let cntF4: i32 = 0;
  let sumF6: f64 = 0.0; let cntF6: i32 = 0;

  for (let aa: i32 = 0; aa < NUM_AA; aa++) {
    const deg = getAADegeneracy(aa);
    if (deg <= 1) continue;
    const n = load<i32>(AA_TOTALS_PTR + (<usize>aa << 2));
    if (n <= 1) continue;

    let sumP2: f64 = 0.0;
    const nf = <f64>n;
    for (let c: i32 = 0; c < NUM_CODONS; c++) {
      if (getCodonAA(c) == aa) {
        const x = <f64>load<i32>(CODON_COUNTS_PTR + (<usize>c << 2));
        const p = x / nf;
        sumP2 += p * p;
      }
    }
    let fHat = (nf * sumP2 - 1.0) / (nf - 1.0);
    const minF = 1.0 / <f64>deg;
    if (fHat < minF) fHat = minF;
    if (fHat > 1.0) fHat = 1.0;

    if (deg == 2) { sumF2 += fHat; cntF2++; }
    else if (deg == 3) { sumF3 += fHat; cntF3++; }
    else if (deg == 4) { sumF4 += fHat; cntF4++; }
    else if (deg == 6) { sumF6 += fHat; cntF6++; }
  }

  const f2 = cntF2 > 0 ? sumF2 / <f64>cntF2 : 0.5;
  const f3 = cntF3 > 0 ? sumF3 / <f64>cntF3 : (1.0 / 3.0);
  const f4 = cntF4 > 0 ? sumF4 / <f64>cntF4 : 0.25;
  const f6 = cntF6 > 0 ? sumF6 / <f64>cntF6 : (1.0 / 6.0);

  let enc = 2.0 + 9.0 / f2 + 1.0 / f3 + 5.0 / f4 + 3.0 / f6;
  if (enc > 61.0) enc = 61.0;
  if (enc < 20.0) enc = 20.0;

  const gc3: f32 = totalCodons > 0 ? <f32>gc3Count / <f32>totalCodons : 0.0;
  const gcPct: f32 = numBases > 0 ? <f32>gcTotal / <f32>numBases : 0.0;

  // Quantize [CAI*1e5, ENC*1e3, GC3*1e5, GC*1e5] via SIMD128 trunc_sat_f32x4_s
  const vec = f32x4(
    cai * 100000.0,
    <f32>enc * 1000.0,
    gc3 * 100000.0,
    gcPct * 100000.0
  );
  v128.store(QUANT_OUT_PTR, i32x4.trunc_sat_f32x4_s(vec));
}
