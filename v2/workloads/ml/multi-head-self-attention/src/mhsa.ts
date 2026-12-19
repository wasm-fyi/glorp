import { cosPoly, sinPoly, expNegF32, hsumF32x4, dotF32x4 } from "./math";

export const SEQ_LEN: i32 = 128;
export const NUM_HEADS: i32 = 8;
export const HEAD_DIM: i32 = 32;
export const D_MODEL: i32 = NUM_HEADS * HEAD_DIM; // 256

export const X_BUF: usize = memory.data(SEQ_LEN * D_MODEL * 4);
export const WQ_BUF: usize = memory.data(D_MODEL * D_MODEL * 4);
export const WK_BUF: usize = memory.data(D_MODEL * D_MODEL * 4);
export const WV_BUF: usize = memory.data(D_MODEL * D_MODEL * 4);
export const WO_BUF: usize = memory.data(D_MODEL * D_MODEL * 4);

export const Q_BUF: usize = memory.data(SEQ_LEN * D_MODEL * 4);
export const K_BUF: usize = memory.data(SEQ_LEN * D_MODEL * 4);
export const V_BUF: usize = memory.data(SEQ_LEN * D_MODEL * 4);
export const ATTN_OUT_BUF: usize = memory.data(SEQ_LEN * D_MODEL * 4);
export const PROJ_OUT_BUF: usize = memory.data(SEQ_LEN * D_MODEL * 4);
export const SCORES_BUF: usize = memory.data(SEQ_LEN * SEQ_LEN * 4);
export const GAMMA_BUF: usize = memory.data(D_MODEL * 4);
export const BETA_BUF: usize = memory.data(D_MODEL * 4);

let rngState: u64 = 0;

@inline
function nextUnit(): f32 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  z = z ^ (z >> 31);
  const u = <f32>(z >> 40) * (<f32>1.0 / <f32>16777216.0);
  return u * <f32>2.0 - <f32>1.0;
}

function fillWeightMatrix(ptr: usize, scale: f32): void {
  const count = D_MODEL * D_MODEL;
  for (let i: i32 = 0; i < count; i++) {
    store<f32>(ptr + (<usize>i << 2), nextUnit() * scale);
  }
}

export function initMhsaModel(seed: u64): void {
  rngState = seed;
  const xavier: f32 = <f32>1.0 / Mathf.sqrt(<f32>D_MODEL);
  fillWeightMatrix(WQ_BUF, xavier);
  fillWeightMatrix(WK_BUF, xavier);
  fillWeightMatrix(WV_BUF, xavier);
  fillWeightMatrix(WO_BUF, xavier * <f32>0.7);

  for (let d: i32 = 0; d < D_MODEL; d++) {
    store<f32>(GAMMA_BUF + (<usize>d << 2), <f32>1.0 + <f32>(d & 7) * <f32>0.02);
    store<f32>(BETA_BUF + (<usize>d << 2), <f32>((d % 5) - 2) * <f32>0.01);
  }

  // Token + sinusoidal positional embedding in X_BUF
  for (let t: i32 = 0; t < SEQ_LEN; t++) {
    const rowOff = <usize>(t * D_MODEL) << 2;
    for (let d: i32 = 0; d < D_MODEL; d++) {
      const freq = <f32>1.0 / Mathf.pow(<f32>10000.0, <f32>(d & ~1) / <f32>D_MODEL);
      const angle = <f32>t * freq;
      const pe = (d & 1) == 0 ? sinPoly(angle) : cosPoly(angle);
      const tok = <f32>0.4 * sinPoly(<f32>((t * 17 + d * 11) & 255) * <f32>0.049) + <f32>0.15 * nextUnit();
      store<f32>(X_BUF + rowOff + (<usize>d << 2), tok + <f32>0.35 * pe);
    }
  }
}

function projectQKV(srcPtr: usize, wPtr: usize, dstPtr: usize): void {
  for (let t: i32 = 0; t < SEQ_LEN; t++) {
    const xRow = srcPtr + (<usize>(t * D_MODEL) << 2);
    const yRow = dstPtr + (<usize>(t * D_MODEL) << 2);
    for (let outCol: i32 = 0; outCol < D_MODEL; outCol++) {
      const wRow = wPtr + (<usize>(outCol * D_MODEL) << 2);
      const val = dotF32x4(xRow, wRow, D_MODEL);
      store<f32>(yRow + (<usize>outCol << 2), val);
    }
  }
}

function runCausalHead(head: i32): void {
  const headOffBytes: usize = <usize>(head * HEAD_DIM) << 2;
  const invSqrtDk: f32 = <f32>1.0 / Mathf.sqrt(<f32>HEAD_DIM);

  for (let i: i32 = 0; i < SEQ_LEN; i++) {
    const qiPtr = Q_BUF + (<usize>(i * D_MODEL) << 2) + headOffBytes;
    const scoreRowPtr = SCORES_BUF + (<usize>(i * SEQ_LEN) << 2);

    // 1. Causal scaled dot-product scores S[i, 0..i]
    let maxScore: f32 = -1e30;
    for (let j: i32 = 0; j <= i; j++) {
      const kjPtr = K_BUF + (<usize>(j * D_MODEL) << 2) + headOffBytes;
      const s = dotF32x4(qiPtr, kjPtr, HEAD_DIM) * invSqrtDk;
      store<f32>(scoreRowPtr + (<usize>j << 2), s);
      if (s > maxScore) maxScore = s;
    }

    // 2. Numerically stable softmax over causal prefix [0..i]
    let sumExp: f32 = 0.0;
    for (let j: i32 = 0; j <= i; j++) {
      const pOff = scoreRowPtr + (<usize>j << 2);
      const p = expNegF32(load<f32>(pOff) - maxScore);
      store<f32>(pOff, p);
      sumExp += p;
    }
    const invSum: f32 = <f32>1.0 / sumExp;
    for (let j: i32 = 0; j <= i; j++) {
      const pOff = scoreRowPtr + (<usize>j << 2);
      store<f32>(pOff, load<f32>(pOff) * invSum);
    }
    // Zero masked future entries for clean matrix state
    for (let j: i32 = i + 1; j < SEQ_LEN; j++) {
      store<f32>(scoreRowPtr + (<usize>j << 2), 0.0);
    }

    // 3. Weighted value accumulation O[i, h] = sum_{j<=i} P[i,j] * V[j, h]
    const outPtr = ATTN_OUT_BUF + (<usize>(i * D_MODEL) << 2) + headOffBytes;
    for (let d: i32 = 0; d < HEAD_DIM; d += 4) {
      v128.store(outPtr + (<usize>d << 2), f32x4.splat(0.0));
    }
    for (let j: i32 = 0; j <= i; j++) {
      const weight = load<f32>(scoreRowPtr + (<usize>j << 2));
      const vw = f32x4.splat(weight);
      const vjPtr = V_BUF + (<usize>(j * D_MODEL) << 2) + headOffBytes;
      for (let d: i32 = 0; d < HEAD_DIM; d += 4) {
        const dOff = <usize>d << 2;
        const vo = v128.load(outPtr + dOff);
        const vv = v128.load(vjPtr + dOff);
        v128.store(outPtr + dOff, f32x4.add(vo, f32x4.mul(vw, vv)));
      }
    }
  }
}

function outputProjectionAndLayerNorm(srcPtr: usize, dstPtr: usize): void {
  const invD: f32 = <f32>1.0 / <f32>D_MODEL;
  for (let t: i32 = 0; t < SEQ_LEN; t++) {
    const aRow = ATTN_OUT_BUF + (<usize>(t * D_MODEL) << 2);
    const xRow = srcPtr + (<usize>(t * D_MODEL) << 2);
    const oRow = dstPtr + (<usize>(t * D_MODEL) << 2);

    // Output linear projection + residual connection
    let sumV = f32x4.splat(0.0);
    for (let d: i32 = 0; d < D_MODEL; d++) {
      const wRow = WO_BUF + (<usize>(d * D_MODEL) << 2);
      const val = dotF32x4(aRow, wRow, D_MODEL) + load<f32>(xRow + (<usize>d << 2));
      store<f32>(oRow + (<usize>d << 2), val);
    }

    for (let d: i32 = 0; d < D_MODEL; d += 4) {
      sumV = f32x4.add(sumV, v128.load(oRow + (<usize>d << 2)));
    }
    const mean = hsumF32x4(sumV) * invD;
    const vMean = f32x4.splat(mean);

    let varV = f32x4.splat(0.0);
    for (let d: i32 = 0; d < D_MODEL; d += 4) {
      const diff = f32x4.sub(v128.load(oRow + (<usize>d << 2)), vMean);
      varV = f32x4.add(varV, f32x4.mul(diff, diff));
    }
    const variance = hsumF32x4(varV) * invD;
    const invStd = <f32>1.0 / Mathf.sqrt(variance + <f32>1e-5);
    const vInvStd = f32x4.splat(invStd);

    for (let d: i32 = 0; d < D_MODEL; d += 4) {
      const off = <usize>d << 2;
      const vx = v128.load(oRow + off);
      const vg = v128.load(GAMMA_BUF + off);
      const vb = v128.load(BETA_BUF + off);
      const norm = f32x4.mul(f32x4.sub(vx, vMean), vInvStd);
      v128.store(oRow + off, f32x4.add(f32x4.mul(norm, vg), vb));
    }
  }
}

export function runMhsaForward(srcPtr: usize, dstPtr: usize): void {
  projectQKV(srcPtr, WQ_BUF, Q_BUF);
  projectQKV(srcPtr, WK_BUF, K_BUF);
  projectQKV(srcPtr, WV_BUF, V_BUF);

  for (let h: i32 = 0; h < NUM_HEADS; h++) {
    runCausalHead(h);
  }

  outputProjectionAndLayerNorm(srcPtr, dstPtr);
}
