import { conv1x1AddSimd, groupNormSiLU } from "./layers";

/**
 * Bottleneck 2D Multi-Head Spatial Self-Attention over HxW tokens (64 tokens @ 8x8, C=64, 4 heads).
 */
export function spatialSelfAttention(
  xPtr: usize,
  outPtr: usize,
  normBufPtr: usize,
  qkvBufPtr: usize,
  attnBufPtr: usize,
  gammaPtr: usize,
  betaPtr: usize,
  qkvWPtr: usize,
  qkvBPtr: usize,
  projWPtr: usize,
  projBPtr: usize,
  c: i32,
  hw: i32,
  numHeads: i32,
  scoresScratchPtr: usize
): void {
  const headDim = c / numHeads;
  const invSqrtD: f32 = 1.0 / Mathf.sqrt(<f32>headDim);

  // 1. Pre-norm GroupNorm + SiLU
  groupNormSiLU(xPtr, normBufPtr, gammaPtr, betaPtr, c, hw, 8);

  // 2. QKV 1x1 projection: [C, HW] -> [3*C, HW]
  conv1x1AddSimd(normBufPtr, qkvBufPtr, qkvWPtr, qkvBPtr, c, c * 3, hw, false);

  const qBase = qkvBufPtr;
  const kBase = qkvBufPtr + (<usize>(c * hw) << 2);
  const vBase = qkvBufPtr + (<usize>(2 * c * hw) << 2);

  // Zero attn output buffer
  const outBytes: usize = <usize>(c * hw) << 2;
  memory.fill(attnBufPtr, 0, outBytes);

  // 3. Multi-head scaled dot-product attention over spatial tokens
  for (let head: i32 = 0; head < numHeads; head++) {
    const chStart = head * headDim;

    for (let qi: i32 = 0; qi < hw; qi++) {
      let maxLogit: f32 = -1e30;

      for (let ki: i32 = 0; ki < hw; ki++) {
        let dot: f32 = 0.0;
        for (let d: i32 = 0; d < headDim; d++) {
          const chOff: usize = <usize>((chStart + d) * hw) << 2;
          const qVal = load<f32>(qBase + chOff + (<usize>qi << 2));
          const kVal = load<f32>(kBase + chOff + (<usize>ki << 2));
          dot += qVal * kVal;
        }
        const scaled = dot * invSqrtD;
        store<f32>(scoresScratchPtr + (<usize>ki << 2), scaled);
        if (scaled > maxLogit) maxLogit = scaled;
      }

      // Softmax across HW key positions
      let sumExp: f32 = 0.0;
      for (let ki: i32 = 0; ki < hw; ki++) {
        const diff = Mathf.max(load<f32>(scoresScratchPtr + (<usize>ki << 2)) - maxLogit, -20.0);
        const e = Mathf.exp(diff);
        store<f32>(scoresScratchPtr + (<usize>ki << 2), e);
        sumExp += e;
      }
      const invSum: f32 = 1.0 / sumExp;

      // Aggregate weighted V tokens into attnBufPtr
      for (let d: i32 = 0; d < headDim; d++) {
        const chOff: usize = <usize>((chStart + d) * hw) << 2;
        let acc: f32 = 0.0;
        for (let ki: i32 = 0; ki < hw; ki++) {
          const wProb = load<f32>(scoresScratchPtr + (<usize>ki << 2)) * invSum;
          acc += wProb * load<f32>(vBase + chOff + (<usize>ki << 2));
        }
        store<f32>(attnBufPtr + chOff + (<usize>qi << 2), acc);
      }
    }
  }

  // 4. Output 1x1 projection + residual add from xPtr
  conv1x1AddSimd(attnBufPtr, outPtr, projWPtr, projBPtr, c, c, hw, false);
  const total = c * hw;
  for (let i: i32 = 0; i < total; i += 4) {
    const off: usize = <usize>i << 2;
    const p = outPtr + off;
    v128.store(p, f32x4.add(v128.load(p), v128.load(xPtr + off)));
  }
}
