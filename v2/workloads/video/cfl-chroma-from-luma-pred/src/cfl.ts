// AV1 Chroma-from-Luma (CfL) intra prediction buffers and SIMD128 kernels.
// Supports chroma blocks up to 32x32 (luma 64x64 in 4:2:0).

export const MAX_CW: i32 = 32;
export const MAX_CH: i32 = 32;
export const MAX_LW: i32 = 64;
export const MAX_LH: i32 = 64;

// Static linear memory workspaces (zero dynamic allocations, 100% idempotent)
export const LUMA_BUF: usize = memory.data(MAX_LW * MAX_LH * 2); // u16[64*64]
export const SUB_BUF: usize = memory.data(MAX_CW * MAX_CH * 2);  // i16[32*32] Q3 luma
export const AC_BUF: usize = memory.data(MAX_CW * MAX_CH * 2);   // i16[32*32] zero-mean Q3 AC
export const CB_TARGET: usize = memory.data(MAX_CW * MAX_CH);    // u8[32*32]
export const CR_TARGET: usize = memory.data(MAX_CW * MAX_CH);    // u8[32*32]
export const CB_PRED: usize = memory.data(MAX_CW * MAX_CH);      // u8[32*32]
export const CR_PRED: usize = memory.data(MAX_CW * MAX_CH);      // u8[32*32]

@inline
function clampU8(v: i32): u8 {
  if (v < 0) return 0;
  if (v > 255) return 255;
  return <u8>v;
}

// Synthesizes a 2W x 2H reconstructed luma block and correlated target Cb/Cr blocks.
export function synthesizeBlock(
  cw: i32,
  ch: i32,
  variant: i32,
  trueAlphaCbQ3: i32,
  trueAlphaCrQ3: i32,
  dcCb: i32,
  dcCr: i32
): void {
  const lw = cw << 1;
  const lh = ch << 1;
  for (let y: i32 = 0; y < lh; y++) {
    for (let x: i32 = 0; x < lw; x++) {
      const dx = x - cw;
      const dy = y - ch;
      let yVal = 112 + ((x * 5 + y * 3 + variant * 17) & 63) - 32;
      if (dx * 2 + dy > variant * 3 - 4) yVal += 36;
      if (dx * dx + dy * dy < (cw * ch) >> 1) yVal -= 22;
      if (yVal < 16) yVal = 16;
      if (yVal > 235) yVal = 235;
      store<u16>(LUMA_BUF + (<usize>(y * MAX_LW + x) << 1), <u16>yVal);
    }
  }

  // Generate reference Cb/Cr correlated with 2x2 subsampled luma plus subtle residual noise
  let sumQ3: i32 = 0;
  for (let cy: i32 = 0; cy < ch; cy++) {
    const y0 = cy << 1;
    for (let cx: i32 = 0; cx < cw; cx++) {
      const x0 = cx << 1;
      const p00 = <i32>load<u16>(LUMA_BUF + (<usize>(y0 * MAX_LW + x0) << 1));
      const p01 = <i32>load<u16>(LUMA_BUF + (<usize>(y0 * MAX_LW + x0 + 1) << 1));
      const p10 = <i32>load<u16>(LUMA_BUF + (<usize>((y0 + 1) * MAX_LW + x0) << 1));
      const p11 = <i32>load<u16>(LUMA_BUF + (<usize>((y0 + 1) * MAX_LW + x0 + 1) << 1));
      const q3 = (p00 + p01 + p10 + p11) << 1;
      sumQ3 += q3;
      store<i16>(SUB_BUF + (<usize>(cy * MAX_CW + cx) << 1), <i16>q3);
    }
  }
  const n = cw * ch;
  const avg = (sumQ3 + (n >> 1)) / n;
  for (let cy: i32 = 0; cy < ch; cy++) {
    for (let cx: i32 = 0; cx < cw; cx++) {
      const off = <usize>(cy * MAX_CW + cx);
      const q3 = <i32>load<i16>(SUB_BUF + (off << 1));
      const ac = q3 - avg;
      const noise = ((cx * 7 + cy * 11 + variant * 5) & 7) - 3;
      const cb = dcCb + ((trueAlphaCbQ3 * ac + 32) >> 6) + noise;
      const cr = dcCr + ((trueAlphaCrQ3 * ac + 32) >> 6) - noise;
      store<u8>(CB_TARGET + off, clampU8(cb));
      store<u8>(CR_TARGET + off, clampU8(cr));
    }
  }
}

// 4:2:0 2x2 luma subsampling into Q3 scale (sum of 4 samples << 1) using SIMD128.
// Also returns the mean Q3 value across the chroma block.
export function subsampleAndCenterSimd(cw: i32, ch: i32): i32 {
  let totalSum: i32 = 0;

  for (let cy: i32 = 0; cy < ch; cy++) {
    const row0Ptr = LUMA_BUF + (<usize>((cy << 1) * MAX_LW) << 1);
    const row1Ptr = LUMA_BUF + (<usize>(((cy << 1) + 1) * MAX_LW) << 1);
    const subPtr = SUB_BUF + (<usize>(cy * MAX_CW) << 1);

    let cx: i32 = 0;
    // Process 4 chroma pixels (8 luma pixels per row) per iteration via SIMD128
    while (cx + 4 <= cw) {
      const lOff = <usize>(cx << 2); // 2*cx u16s = 4*cx bytes
      const r0 = v128.load(row0Ptr + lOff);
      const r1 = v128.load(row1Ptr + lOff);
      const vsum = i16x8.add(r0, r1);
      // Pairwise horizontal add of adjacent u16 lanes -> i32x4
      const one = i16x8.splat(1);
      const pairSums = i32x4.dot_i16x8_s(vsum, one);
      // Scale by 2 (<< 1) to get Q3 subsampled luma: (p00+p01+p10+p11) * 2
      const q3_4 = i32x4.shl(pairSums, 1);

      totalSum +=
        i32x4.extract_lane(q3_4, 0) +
        i32x4.extract_lane(q3_4, 1) +
        i32x4.extract_lane(q3_4, 2) +
        i32x4.extract_lane(q3_4, 3);

      const packed = i16x8.narrow_i32x4_s(q3_4, q3_4);
      store<u64>(subPtr + (<usize>cx << 1), i64x2.extract_lane(packed, 0));
      cx += 4;
    }

    while (cx < cw) {
      const lx = cx << 1;
      const p00 = <i32>load<u16>(row0Ptr + (<usize>lx << 1));
      const p01 = <i32>load<u16>(row0Ptr + (<usize>(lx + 1) << 1));
      const p10 = <i32>load<u16>(row1Ptr + (<usize>lx << 1));
      const p11 = <i32>load<u16>(row1Ptr + (<usize>(lx + 1) << 1));
      const q3 = (p00 + p01 + p10 + p11) << 1;
      totalSum += q3;
      store<i16>(subPtr + (<usize>cx << 1), <i16>q3);
      cx++;
    }
  }

  const n = cw * ch;
  const avg = (totalSum + (n >> 1)) / n;
  const vAvg = i16x8.splat(<i16>avg);

  // Subtract DC average across SUB_BUF -> AC_BUF via SIMD128
  for (let cy: i32 = 0; cy < ch; cy++) {
    const subPtr = SUB_BUF + (<usize>(cy * MAX_CW) << 1);
    const acPtr = AC_BUF + (<usize>(cy * MAX_CW) << 1);
    let cx: i32 = 0;
    while (cx + 8 <= cw) {
      const s = v128.load(subPtr + (<usize>cx << 1));
      v128.store(acPtr + (<usize>cx << 1), i16x8.sub(s, vAvg));
      cx += 8;
    }
    while (cx < cw) {
      const off = <usize>cx << 1;
      store<i16>(acPtr + off, <i16>(<i32>load<i16>(subPtr + off) - avg));
      cx++;
    }
  }

  return avg;
}

// Estimates optimal AV1 CfL alpha (quantized to Q3 in [-16, +16]) by least-squares
// linear regression over zero-mean luma AC and chroma residuals using f32x4 SIMD
// and saturating float-to-int conversion (`i32x4.trunc_sat_f32x4_s`).
export function estimateAlphaQ3Simd(chromaTargetPtr: usize, dcPred: i32, cw: i32, ch: i32): i32 {
  let vCov = f32x4.splat(0.0);
  let vVar = f32x4.splat(0.0);
  const vDc = i32x4.splat(dcPred);

  for (let cy: i32 = 0; cy < ch; cy++) {
    const acPtr = AC_BUF + (<usize>(cy * MAX_CW) << 1);
    const cPtr = chromaTargetPtr + <usize>(cy * MAX_CW);
    let cx: i32 = 0;
    while (cx + 4 <= cw) {
      // Load 4 i16 AC values and sign-extend to i32x4
      const acLo = i32x4.extend_low_i16x8_s(v128.load64_zero(acPtr + (<usize>cx << 1)));
      // Load 4 u8 chroma values and zero-extend to i32x4
      const c32 = <i32>load<u32>(cPtr + <usize>cx);
      const cVec = i32x4.extend_low_i16x8_u(i16x8.extend_low_i8x16_u(i32x4.splat(c32)));
      const cRes = i32x4.sub(cVec, vDc);

      const fAc = f32x4.convert_i32x4_s(acLo);
      const fCr = f32x4.convert_i32x4_s(cRes);
      vCov = f32x4.add(vCov, f32x4.mul(fAc, fCr));
      vVar = f32x4.add(vVar, f32x4.mul(fAc, fAc));
      cx += 4;
    }
  }

  const cov =
    f32x4.extract_lane(vCov, 0) +
    f32x4.extract_lane(vCov, 1) +
    f32x4.extract_lane(vCov, 2) +
    f32x4.extract_lane(vCov, 3);
  const variance =
    f32x4.extract_lane(vVar, 0) +
    f32x4.extract_lane(vVar, 1) +
    f32x4.extract_lane(vVar, 2) +
    f32x4.extract_lane(vVar, 3);

  if (variance < 1.0) return 0;

  // alpha_q3 = round(64.0 * cov / variance) because pred = dc + (alpha_q3 * ac) / 64
  const ratio = (64.0 * cov) / variance;
  const rounded = ratio >= 0.0 ? ratio + 0.5 : ratio - 0.5;
  const satVec = i32x4.trunc_sat_f32x4_s(f32x4.splat(<f32>rounded));
  let alphaQ3 = i32x4.extract_lane(satVec, 0);
  if (alphaQ3 < -16) alphaQ3 = -16;
  if (alphaQ3 > 16) alphaQ3 = 16;
  return alphaQ3;
}

// AV1 CfL prediction: pred = clamp(dc_pred + ((alpha_q3 * ac + 32) >> 6), 0, 255)
// Vectorized with SIMD128 `i32x4` multiply-shift and `u8x16` narrowing saturation.
export function predictCflBlockSimd(
  outPtr: usize,
  dcPred: i32,
  alphaQ3: i32,
  cw: i32,
  ch: i32
): void {
  const vAlpha = i32x4.splat(alphaQ3);
  const vRound = i32x4.splat(32);
  const vDc = i32x4.splat(dcPred);

  for (let cy: i32 = 0; cy < ch; cy++) {
    const acPtr = AC_BUF + (<usize>(cy * MAX_CW) << 1);
    const dstRow = outPtr + <usize>(cy * MAX_CW);
    let cx: i32 = 0;

    while (cx + 8 <= cw) {
      const ac8 = v128.load(acPtr + (<usize>cx << 1));
      const acLo = i32x4.extend_low_i16x8_s(ac8);
      const acHi = i32x4.extend_high_i16x8_s(ac8);

      const pLo = i32x4.add(vDc, i32x4.shr_s(i32x4.add(i32x4.mul(acLo, vAlpha), vRound), 6));
      const pHi = i32x4.add(vDc, i32x4.shr_s(i32x4.add(i32x4.mul(acHi, vAlpha), vRound), 6));

      const p16 = i16x8.narrow_i32x4_s(pLo, pHi);
      const p8 = i8x16.narrow_i16x8_u(p16, p16);
      store<u64>(dstRow + <usize>cx, i64x2.extract_lane(p8, 0));
      cx += 8;
    }

    while (cx < cw) {
      const ac = <i32>load<i16>(acPtr + (<usize>cx << 1));
      const pred = dcPred + ((alphaQ3 * ac + 32) >> 6);
      store<u8>(dstRow + <usize>cx, clampU8(pred));
      cx++;
    }
  }
}
