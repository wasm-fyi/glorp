// SIMD128 8x8 Loeffler DCT-II / IDCT-II butterfly and quantized zigzag codec.
// Actively uses v128 f32x4 butterflies, v128.shuffle<f32> 4x4 transposes,
// and i32x4.trunc_sat_f32x4_s saturating float-to-int rounding.

import { ZIGZAG_PTR } from "./tables";

const C1_VAL: f32 = 1.387039845; // sqrt(2) * cos(1 * pi / 16)
const C3_VAL: f32 = 1.175875602; // sqrt(2) * cos(3 * pi / 16)
const C5_VAL: f32 = 0.785694958; // sqrt(2) * cos(5 * pi / 16)
const C7_VAL: f32 = 0.275899379; // sqrt(2) * cos(7 * pi / 16)
const SQRT2_C6: f32 = 0.541196100; // sqrt(2) * cos(3 * pi / 8)
const SQRT2_S6: f32 = 1.306562965; // sqrt(2) * sin(3 * pi / 8)

// Working 8x8 float block (64 * 4 = 256 bytes) & i32 quantized block (256 bytes)
export const DCT_F32_BLOCK_PTR: usize = memory.data(256);
export const DCT_I32_BLOCK_PTR: usize = memory.data(256);
const TMP_T_PTR: usize = memory.data(256);

@inline
function transpose4x4(
  r0: v128,
  r1: v128,
  r2: v128,
  r3: v128,
  outPtr: usize,
  rowStride: usize
): void {
  let t0 = v128.shuffle<f32>(r0, r1, 0, 4, 1, 5);
  let t1 = v128.shuffle<f32>(r0, r1, 2, 6, 3, 7);
  let t2 = v128.shuffle<f32>(r2, r3, 0, 4, 1, 5);
  let t3 = v128.shuffle<f32>(r2, r3, 2, 6, 3, 7);

  v128.store(outPtr + 0 * rowStride, v128.shuffle<f32>(t0, t2, 0, 1, 4, 5));
  v128.store(outPtr + 1 * rowStride, v128.shuffle<f32>(t0, t2, 2, 3, 6, 7));
  v128.store(outPtr + 2 * rowStride, v128.shuffle<f32>(t1, t3, 0, 1, 4, 5));
  v128.store(outPtr + 3 * rowStride, v128.shuffle<f32>(t1, t3, 2, 3, 6, 7));
}

function transpose8x8(srcPtr: usize, dstPtr: usize): void {
  // Top-left 4x4 -> dst top-left
  transpose4x4(
    v128.load(srcPtr + 0 * 32),
    v128.load(srcPtr + 1 * 32),
    v128.load(srcPtr + 2 * 32),
    v128.load(srcPtr + 3 * 32),
    dstPtr,
    32
  );
  // Bottom-left 4x4 -> dst top-right
  transpose4x4(
    v128.load(srcPtr + 4 * 32),
    v128.load(srcPtr + 5 * 32),
    v128.load(srcPtr + 6 * 32),
    v128.load(srcPtr + 7 * 32),
    dstPtr + 16,
    32
  );
  // Top-right 4x4 -> dst bottom-left
  transpose4x4(
    v128.load(srcPtr + 0 * 32 + 16),
    v128.load(srcPtr + 1 * 32 + 16),
    v128.load(srcPtr + 2 * 32 + 16),
    v128.load(srcPtr + 3 * 32 + 16),
    dstPtr + 4 * 32,
    32
  );
  // Bottom-right 4x4 -> dst bottom-right
  transpose4x4(
    v128.load(srcPtr + 4 * 32 + 16),
    v128.load(srcPtr + 5 * 32 + 16),
    v128.load(srcPtr + 6 * 32 + 16),
    v128.load(srcPtr + 7 * 32 + 16),
    dstPtr + 4 * 32 + 16,
    32
  );
}

// 4-way parallel 8-point 1D Forward DCT butterfly on columns (strideBytes = 32)
@inline
function fdct1d4(ptr: usize): void {
  let x0 = v128.load(ptr + 0 * 32);
  let x1 = v128.load(ptr + 1 * 32);
  let x2 = v128.load(ptr + 2 * 32);
  let x3 = v128.load(ptr + 3 * 32);
  let x4 = v128.load(ptr + 4 * 32);
  let x5 = v128.load(ptr + 5 * 32);
  let x6 = v128.load(ptr + 6 * 32);
  let x7 = v128.load(ptr + 7 * 32);

  let t0 = f32x4.add(x0, x7);
  let t7 = f32x4.sub(x0, x7);
  let t1 = f32x4.add(x1, x6);
  let t6 = f32x4.sub(x1, x6);
  let t2 = f32x4.add(x2, x5);
  let t5 = f32x4.sub(x2, x5);
  let t3 = f32x4.add(x3, x4);
  let t4 = f32x4.sub(x3, x4);

  let e0 = f32x4.add(t0, t3);
  let e3 = f32x4.sub(t0, t3);
  let e1 = f32x4.add(t1, t2);
  let e2 = f32x4.sub(t1, t2);

  let vc6 = f32x4.splat(SQRT2_C6);
  let vs6 = f32x4.splat(SQRT2_S6);

  let y0 = f32x4.add(e0, e1);
  let y4 = f32x4.sub(e0, e1);
  let y2 = f32x4.add(f32x4.mul(e3, vs6), f32x4.mul(e2, vc6));
  let y6 = f32x4.sub(f32x4.mul(e3, vc6), f32x4.mul(e2, vs6));

  let vc1 = f32x4.splat(C1_VAL);
  let vc3 = f32x4.splat(C3_VAL);
  let vc5 = f32x4.splat(C5_VAL);
  let vc7 = f32x4.splat(C7_VAL);

  let y1 = f32x4.add(
    f32x4.add(f32x4.mul(t7, vc1), f32x4.mul(t6, vc3)),
    f32x4.add(f32x4.mul(t5, vc5), f32x4.mul(t4, vc7))
  );
  let y3 = f32x4.sub(
    f32x4.sub(f32x4.mul(t7, vc3), f32x4.mul(t6, vc7)),
    f32x4.add(f32x4.mul(t5, vc1), f32x4.mul(t4, vc5))
  );
  let y5 = f32x4.add(
    f32x4.sub(f32x4.mul(t7, vc5), f32x4.mul(t6, vc1)),
    f32x4.add(f32x4.mul(t5, vc7), f32x4.mul(t4, vc3))
  );
  let y7 = f32x4.sub(
    f32x4.sub(f32x4.mul(t7, vc7), f32x4.mul(t6, vc5)),
    f32x4.sub(f32x4.mul(t4, vc1), f32x4.mul(t5, vc3))
  );

  v128.store(ptr + 0 * 32, y0);
  v128.store(ptr + 1 * 32, y1);
  v128.store(ptr + 2 * 32, y2);
  v128.store(ptr + 3 * 32, y3);
  v128.store(ptr + 4 * 32, y4);
  v128.store(ptr + 5 * 32, y5);
  v128.store(ptr + 6 * 32, y6);
  v128.store(ptr + 7 * 32, y7);
}

// 4-way parallel 8-point 1D Inverse DCT butterfly (strideBytes = 32)
@inline
function idct1d4(ptr: usize): void {
  let y0 = v128.load(ptr + 0 * 32);
  let y1 = v128.load(ptr + 1 * 32);
  let y2 = v128.load(ptr + 2 * 32);
  let y3 = v128.load(ptr + 3 * 32);
  let y4 = v128.load(ptr + 4 * 32);
  let y5 = v128.load(ptr + 5 * 32);
  let y6 = v128.load(ptr + 6 * 32);
  let y7 = v128.load(ptr + 7 * 32);

  let e0 = f32x4.add(y0, y4);
  let e1 = f32x4.sub(y0, y4);

  let vc6 = f32x4.splat(SQRT2_C6);
  let vs6 = f32x4.splat(SQRT2_S6);
  let e3 = f32x4.add(f32x4.mul(y2, vs6), f32x4.mul(y6, vc6));
  let e2 = f32x4.sub(f32x4.mul(y2, vc6), f32x4.mul(y6, vs6));

  let t0 = f32x4.add(e0, e3);
  let t3 = f32x4.sub(e0, e3);
  let t1 = f32x4.add(e1, e2);
  let t2 = f32x4.sub(e1, e2);

  let vc1 = f32x4.splat(C1_VAL);
  let vc3 = f32x4.splat(C3_VAL);
  let vc5 = f32x4.splat(C5_VAL);
  let vc7 = f32x4.splat(C7_VAL);

  let t7 = f32x4.add(
    f32x4.add(f32x4.mul(y1, vc1), f32x4.mul(y3, vc3)),
    f32x4.add(f32x4.mul(y5, vc5), f32x4.mul(y7, vc7))
  );
  let t6 = f32x4.sub(
    f32x4.sub(f32x4.mul(y1, vc3), f32x4.mul(y3, vc7)),
    f32x4.add(f32x4.mul(y5, vc1), f32x4.mul(y7, vc5))
  );
  let t5 = f32x4.add(
    f32x4.sub(f32x4.mul(y1, vc5), f32x4.mul(y3, vc1)),
    f32x4.add(f32x4.mul(y5, vc7), f32x4.mul(y7, vc3))
  );
  let t4 = f32x4.sub(
    f32x4.sub(f32x4.mul(y1, vc7), f32x4.mul(y3, vc5)),
    f32x4.sub(f32x4.mul(y7, vc1), f32x4.mul(y5, vc3))
  );

  v128.store(ptr + 0 * 32, f32x4.add(t0, t7));
  v128.store(ptr + 1 * 32, f32x4.add(t1, t6));
  v128.store(ptr + 2 * 32, f32x4.add(t2, t5));
  v128.store(ptr + 3 * 32, f32x4.add(t3, t4));
  v128.store(ptr + 4 * 32, f32x4.sub(t3, t4));
  v128.store(ptr + 5 * 32, f32x4.sub(t2, t5));
  v128.store(ptr + 6 * 32, f32x4.sub(t1, t6));
  v128.store(ptr + 7 * 32, f32x4.sub(t0, t7));
}

// Forward 2D DCT on DCT_F32_BLOCK_PTR, then quantize with invQuantPtr (includes 1/8 scale)
// using i32x4.trunc_sat_f32x4_s and store zigzag-ordered coefficients into zzOutPtr.
export function fdctAndQuantizeBlock(invQuantPtr: usize, zzOutPtr: usize): void {
  // 1. Transpose so rows become columns
  transpose8x8(DCT_F32_BLOCK_PTR, TMP_T_PTR);
  // 2. 1D FDCT across original rows (now columns of TMP_T_PTR)
  fdct1d4(TMP_T_PTR);
  fdct1d4(TMP_T_PTR + 16);
  // 3. Transpose back
  transpose8x8(TMP_T_PTR, DCT_F32_BLOCK_PTR);
  // 4. 1D FDCT across columns
  fdct1d4(DCT_F32_BLOCK_PTR);
  fdct1d4(DCT_F32_BLOCK_PTR + 16);

  // 5. Quantize all 64 floats in 16 SIMD steps with saturating float-to-int
  for (let off: usize = 0; off < 256; off += 16) {
    let coeff = v128.load(DCT_F32_BLOCK_PTR + off);
    let invQ = v128.load(invQuantPtr + off);
    let scaled = f32x4.nearest(f32x4.mul(coeff, invQ));
    let q = i32x4.trunc_sat_f32x4_s(scaled);
    v128.store(DCT_I32_BLOCK_PTR + off, q);
  }

  // 6. Permute into JPEG zigzag scan order
  for (let i: usize = 0; i < 64; i++) {
    let naturalIdx = <usize>load<u8>(ZIGZAG_PTR + i);
    store<i32>(zzOutPtr + (i << 2), load<i32>(DCT_I32_BLOCK_PTR + (naturalIdx << 2)));
  }
}

// Inverse zigzag + dequantize with quantPtr (includes 1/8 IDCT scale) + 2D SIMD IDCT,
// writing clamped [0, 255] u8 samples into outU8Ptr (8x8 stride = 8).
export function dequantAndIdctBlock(zzInPtr: usize, quantPtr: usize, outU8Ptr: usize): void {
  // 1. Inverse zigzag into DCT_I32_BLOCK_PTR
  for (let i: usize = 0; i < 64; i++) {
    let naturalIdx = <usize>load<u8>(ZIGZAG_PTR + i);
    store<i32>(DCT_I32_BLOCK_PTR + (naturalIdx << 2), load<i32>(zzInPtr + (i << 2)));
  }

  // 2. Dequantize via f32x4.convert_i32x4_s * quantPtr (which includes 1/8 scale)
  for (let off: usize = 0; off < 256; off += 16) {
    let q = v128.load(DCT_I32_BLOCK_PTR + off);
    let qScale = v128.load(quantPtr + off);
    let dq = f32x4.mul(f32x4.convert_i32x4_s(q), qScale);
    v128.store(DCT_F32_BLOCK_PTR + off, dq);
  }

  // 3. Row IDCT (via transpose)
  transpose8x8(DCT_F32_BLOCK_PTR, TMP_T_PTR);
  idct1d4(TMP_T_PTR);
  idct1d4(TMP_T_PTR + 16);
  transpose8x8(TMP_T_PTR, DCT_F32_BLOCK_PTR);

  // 4. Column IDCT
  idct1d4(DCT_F32_BLOCK_PTR);
  idct1d4(DCT_F32_BLOCK_PTR + 16);

  // 5. Level shift (+128), round & clamp [0, 255] using SIMD
  let vBias = f32x4.splat(128.0);
  let vZero = i32x4.splat(0);
  let vMax = i32x4.splat(255);
  for (let r: usize = 0; r < 8; r++) {
    let rowOff = r * 32;
    let f0 = f32x4.nearest(f32x4.add(v128.load(DCT_F32_BLOCK_PTR + rowOff), vBias));
    let f1 = f32x4.nearest(f32x4.add(v128.load(DCT_F32_BLOCK_PTR + rowOff + 16), vBias));
    let i0 = i32x4.min_s(i32x4.max_s(i32x4.trunc_sat_f32x4_s(f0), vZero), vMax);
    let i1 = i32x4.min_s(i32x4.max_s(i32x4.trunc_sat_f32x4_s(f1), vZero), vMax);
    let dst = outU8Ptr + r * 8;
    store<u8>(dst + 0, <u8>i32x4.extract_lane(i0, 0));
    store<u8>(dst + 1, <u8>i32x4.extract_lane(i0, 1));
    store<u8>(dst + 2, <u8>i32x4.extract_lane(i0, 2));
    store<u8>(dst + 3, <u8>i32x4.extract_lane(i0, 3));
    store<u8>(dst + 4, <u8>i32x4.extract_lane(i1, 0));
    store<u8>(dst + 5, <u8>i32x4.extract_lane(i1, 1));
    store<u8>(dst + 6, <u8>i32x4.extract_lane(i1, 2));
    store<u8>(dst + 7, <u8>i32x4.extract_lane(i1, 3));
  }
}
