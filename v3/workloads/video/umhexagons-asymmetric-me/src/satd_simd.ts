import { RESID16_PTR, WIDTH } from "./constants";

/**
 * SIMD 16x16 SAD between two buffers in linear memory (arbitrary strides).
 */
export function simdSad16x16Mem(
  curPtr: usize,
  curStride: i32,
  predPtr: usize,
  predStride: i32
): i32 {
  let acc = i32x4.splat(0);
  for (let y: i32 = 0; y < 16; y++) {
    const vc = v128.load(curPtr + <usize>(y * curStride));
    const vp = v128.load(predPtr + <usize>(y * predStride));
    const d1 = u8x16.sub_sat(vc, vp);
    const d2 = u8x16.sub_sat(vp, vc);
    const diff = v128.or(d1, d2);
    const w16 = i16x8.extadd_pairwise_u(diff);
    const w32 = i32x4.extadd_pairwise_u(w16);
    acc = i32x4.add(acc, w32);
  }
  return (
    i32x4.extract_lane(acc, 0) +
    i32x4.extract_lane(acc, 1) +
    i32x4.extract_lane(acc, 2) +
    i32x4.extract_lane(acc, 3)
  );
}

/**
 * 4x4 Walsh-Hadamard SATD on a 4x4 sub-block inside a 16x16 comparison.
 */
@inline
function satd4x4(curPtr: usize, curStride: i32, predPtr: usize, predStride: i32): i32 {
  let m00: i32 = <i32>load<u8>(curPtr) - <i32>load<u8>(predPtr);
  let m01: i32 = <i32>load<u8>(curPtr + 1) - <i32>load<u8>(predPtr + 1);
  let m02: i32 = <i32>load<u8>(curPtr + 2) - <i32>load<u8>(predPtr + 2);
  let m03: i32 = <i32>load<u8>(curPtr + 3) - <i32>load<u8>(predPtr + 3);

  const c1 = curPtr + <usize>curStride;
  const p1 = predPtr + <usize>predStride;
  let m10: i32 = <i32>load<u8>(c1) - <i32>load<u8>(p1);
  let m11: i32 = <i32>load<u8>(c1 + 1) - <i32>load<u8>(p1 + 1);
  let m12: i32 = <i32>load<u8>(c1 + 2) - <i32>load<u8>(p1 + 2);
  let m13: i32 = <i32>load<u8>(c1 + 3) - <i32>load<u8>(p1 + 3);

  const c2 = c1 + <usize>curStride;
  const p2 = p1 + <usize>predStride;
  let m20: i32 = <i32>load<u8>(c2) - <i32>load<u8>(p2);
  let m21: i32 = <i32>load<u8>(c2 + 1) - <i32>load<u8>(p2 + 1);
  let m22: i32 = <i32>load<u8>(c2 + 2) - <i32>load<u8>(p2 + 2);
  let m23: i32 = <i32>load<u8>(c2 + 3) - <i32>load<u8>(p2 + 3);

  const c3 = c2 + <usize>curStride;
  const p3 = p2 + <usize>predStride;
  let m30: i32 = <i32>load<u8>(c3) - <i32>load<u8>(p3);
  let m31: i32 = <i32>load<u8>(c3 + 1) - <i32>load<u8>(p3 + 1);
  let m32: i32 = <i32>load<u8>(c3 + 2) - <i32>load<u8>(p3 + 2);
  let m33: i32 = <i32>load<u8>(c3 + 3) - <i32>load<u8>(p3 + 3);

  // Horizontal 1D Hadamard
  let a0 = m00 + m03; let a3 = m00 - m03; let a1 = m01 + m02; let a2 = m01 - m02;
  m00 = a0 + a1; m01 = a3 + a2; m02 = a0 - a1; m03 = a3 - a2;

  a0 = m10 + m13; a3 = m10 - m13; a1 = m11 + m12; a2 = m11 - m12;
  m10 = a0 + a1; m11 = a3 + a2; m12 = a0 - a1; m13 = a3 - a2;

  a0 = m20 + m23; a3 = m20 - m23; a1 = m21 + m22; a2 = m21 - m22;
  m20 = a0 + a1; m21 = a3 + a2; m22 = a0 - a1; m23 = a3 - a2;

  a0 = m30 + m33; a3 = m30 - m33; a1 = m31 + m32; a2 = m31 - m32;
  m30 = a0 + a1; m31 = a3 + a2; m32 = a0 - a1; m33 = a3 - a2;

  // Vertical 1D Hadamard + abs sum
  let sum: i32 = 0;

  // col 0
  a0 = m00 + m30; a3 = m00 - m30; a1 = m10 + m20; a2 = m10 - m20;
  sum += abs(a0 + a1) + abs(a3 + a2) + abs(a0 - a1) + abs(a3 - a2);
  // col 1
  a0 = m01 + m31; a3 = m01 - m31; a1 = m11 + m21; a2 = m11 - m21;
  sum += abs(a0 + a1) + abs(a3 + a2) + abs(a0 - a1) + abs(a3 - a2);
  // col 2
  a0 = m02 + m32; a3 = m02 - m32; a1 = m12 + m22; a2 = m12 - m22;
  sum += abs(a0 + a1) + abs(a3 + a2) + abs(a0 - a1) + abs(a3 - a2);
  // col 3
  a0 = m03 + m33; a3 = m03 - m33; a1 = m13 + m23; a2 = m13 - m23;
  sum += abs(a0 + a1) + abs(a3 + a2) + abs(a0 - a1) + abs(a3 - a2);

  return (sum + 1) >> 1;
}

/**
 * Computes 16x16 Hadamard SATD across sixteen 4x4 sub-blocks.
 */
export function computeSatd16x16(
  curPtr: usize,
  curStride: i32,
  predPtr: usize,
  predStride: i32
): i32 {
  let total: i32 = 0;
  for (let by: i32 = 0; by < 16; by += 4) {
    for (let bx: i32 = 0; bx < 16; bx += 4) {
      total += satd4x4(
        curPtr + <usize>(by * curStride + bx),
        curStride,
        predPtr + <usize>(by * predStride + bx),
        predStride
      );
    }
  }
  return total;
}

/**
 * Writes 16x16 signed motion-compensated residual into RESID16_PTR and returns SSE.
 */
export function writeResidualAndSse(
  curPtr: usize,
  predPtr: usize,
  predStride: i32
): i64 {
  let sse: i64 = 0;
  for (let y: i32 = 0; y < 16; y++) {
    const cRow = curPtr + <usize>(y * WIDTH);
    const pRow = predPtr + <usize>(y * predStride);
    const rRow = RESID16_PTR + <usize>((y * 16) << 1);
    for (let x: i32 = 0; x < 16; x++) {
      const diff = <i32>load<u8>(cRow + <usize>x) - <i32>load<u8>(pRow + <usize>x);
      store<i16>(rRow + <usize>(x << 1), <i16>diff);
      sse += <i64>(diff * diff);
    }
  }
  return sse;
}
