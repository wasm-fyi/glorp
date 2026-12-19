// 9-tap separable Gaussian pre-filter over (M1, M2) shadow moment buffers using SIMD128.

import { M1_PTR, M2_PTR, SM_RES, TMP_M1_PTR, TMP_M2_PTR } from "./shadow_render";

// Exact normalized 9-tap Gaussian kernel (sigma = 1.8, sum = 1.0)
const W0: f32 = 0.224174;
const W1: f32 = 0.192116;
const W2: f32 = 0.120921;
const W3: f32 = 0.055898;
const W4: f32 = 0.018978;

// Separable horizontal pass: reads (M1_PTR, M2_PTR), writes (TMP_M1_PTR, TMP_M2_PTR).
function blurHorizontal9Tap(): void {
  const w0v = f32x4.splat(W0);
  const w1v = f32x4.splat(W1);
  const w2v = f32x4.splat(W2);
  const w3v = f32x4.splat(W3);
  const w4v = f32x4.splat(W4);

  for (let y: i32 = 0; y < SM_RES; y++) {
    const rowOff: usize = <usize>y * <usize>SM_RES;

    // Clamped border columns x = 0..3
    for (let x: i32 = 0; x < 4; x++) {
      let s1: f32 = 0.0;
      let s2: f32 = 0.0;
      for (let k: i32 = -4; k <= 4; k++) {
        const sx = max<i32>(0, x + k);
        const w = k == 0 ? W0 : (abs<i32>(k) == 1 ? W1 : (abs<i32>(k) == 2 ? W2 : (abs<i32>(k) == 3 ? W3 : W4)));
        const p = (rowOff + <usize>sx) * 4;
        s1 += load<f32>(M1_PTR + p) * w;
        s2 += load<f32>(M2_PTR + p) * w;
      }
      const dst = (rowOff + <usize>x) * 4;
      store<f32>(TMP_M1_PTR + dst, s1);
      store<f32>(TMP_M2_PTR + dst, s2);
    }

    // Vectorized interior x = 4..SM_RES-8 in 4-texel SIMD128 chunks
    for (let x: i32 = 4; x <= SM_RES - 8; x += 4) {
      const off = (rowOff + <usize>x) * 4;

      let acc1 = f32x4.mul(v128.load(M1_PTR + off), w0v);
      let acc2 = f32x4.mul(v128.load(M2_PTR + off), w0v);

      acc1 = f32x4.add(acc1, f32x4.mul(f32x4.add(v128.load(M1_PTR + off - 4), v128.load(M1_PTR + off + 4)), w1v));
      acc2 = f32x4.add(acc2, f32x4.mul(f32x4.add(v128.load(M2_PTR + off - 4), v128.load(M2_PTR + off + 4)), w1v));

      acc1 = f32x4.add(acc1, f32x4.mul(f32x4.add(v128.load(M1_PTR + off - 8), v128.load(M1_PTR + off + 8)), w2v));
      acc2 = f32x4.add(acc2, f32x4.mul(f32x4.add(v128.load(M2_PTR + off - 8), v128.load(M2_PTR + off + 8)), w2v));

      acc1 = f32x4.add(acc1, f32x4.mul(f32x4.add(v128.load(M1_PTR + off - 12), v128.load(M1_PTR + off + 12)), w3v));
      acc2 = f32x4.add(acc2, f32x4.mul(f32x4.add(v128.load(M2_PTR + off - 12), v128.load(M2_PTR + off + 12)), w3v));

      acc1 = f32x4.add(acc1, f32x4.mul(f32x4.add(v128.load(M1_PTR + off - 16), v128.load(M1_PTR + off + 16)), w4v));
      acc2 = f32x4.add(acc2, f32x4.mul(f32x4.add(v128.load(M2_PTR + off - 16), v128.load(M2_PTR + off + 16)), w4v));

      v128.store(TMP_M1_PTR + off, acc1);
      v128.store(TMP_M2_PTR + off, acc2);
    }

    // Clamped border columns x = SM_RES-4..SM_RES-1
    for (let x: i32 = SM_RES - 4; x < SM_RES; x++) {
      let s1: f32 = 0.0;
      let s2: f32 = 0.0;
      for (let k: i32 = -4; k <= 4; k++) {
        const sx = min<i32>(SM_RES - 1, x + k);
        const w = k == 0 ? W0 : (abs<i32>(k) == 1 ? W1 : (abs<i32>(k) == 2 ? W2 : (abs<i32>(k) == 3 ? W3 : W4)));
        const p = (rowOff + <usize>sx) * 4;
        s1 += load<f32>(M1_PTR + p) * w;
        s2 += load<f32>(M2_PTR + p) * w;
      }
      const dst = (rowOff + <usize>x) * 4;
      store<f32>(TMP_M1_PTR + dst, s1);
      store<f32>(TMP_M2_PTR + dst, s2);
    }
  }
}

// Separable vertical pass: reads (TMP_M1_PTR, TMP_M2_PTR), writes (M1_PTR, M2_PTR).
function blurVertical9Tap(): void {
  const w0v = f32x4.splat(W0);
  const w1v = f32x4.splat(W1);
  const w2v = f32x4.splat(W2);
  const w3v = f32x4.splat(W3);
  const w4v = f32x4.splat(W4);

  for (let y: i32 = 0; y < SM_RES; y++) {
    const ym4 = max<i32>(0, y - 4);
    const ym3 = max<i32>(0, y - 3);
    const ym2 = max<i32>(0, y - 2);
    const ym1 = max<i32>(0, y - 1);
    const yp1 = min<i32>(SM_RES - 1, y + 1);
    const yp2 = min<i32>(SM_RES - 1, y + 2);
    const yp3 = min<i32>(SM_RES - 1, y + 3);
    const yp4 = min<i32>(SM_RES - 1, y + 4);

    const r0 = <usize>y * <usize>SM_RES;
    const rm1 = <usize>ym1 * <usize>SM_RES;
    const rm2 = <usize>ym2 * <usize>SM_RES;
    const rm3 = <usize>ym3 * <usize>SM_RES;
    const rm4 = <usize>ym4 * <usize>SM_RES;
    const rp1 = <usize>yp1 * <usize>SM_RES;
    const rp2 = <usize>yp2 * <usize>SM_RES;
    const rp3 = <usize>yp3 * <usize>SM_RES;
    const rp4 = <usize>yp4 * <usize>SM_RES;

    for (let x: i32 = 0; x < SM_RES; x += 4) {
      const col = <usize>x;
      const dst = (r0 + col) * 4;

      let acc1 = f32x4.mul(v128.load(TMP_M1_PTR + dst), w0v);
      let acc2 = f32x4.mul(v128.load(TMP_M2_PTR + dst), w0v);

      acc1 = f32x4.add(acc1, f32x4.mul(f32x4.add(v128.load(TMP_M1_PTR + (rm1 + col) * 4), v128.load(TMP_M1_PTR + (rp1 + col) * 4)), w1v));
      acc2 = f32x4.add(acc2, f32x4.mul(f32x4.add(v128.load(TMP_M2_PTR + (rm1 + col) * 4), v128.load(TMP_M2_PTR + (rp1 + col) * 4)), w1v));

      acc1 = f32x4.add(acc1, f32x4.mul(f32x4.add(v128.load(TMP_M1_PTR + (rm2 + col) * 4), v128.load(TMP_M1_PTR + (rp2 + col) * 4)), w2v));
      acc2 = f32x4.add(acc2, f32x4.mul(f32x4.add(v128.load(TMP_M2_PTR + (rm2 + col) * 4), v128.load(TMP_M2_PTR + (rp2 + col) * 4)), w2v));

      acc1 = f32x4.add(acc1, f32x4.mul(f32x4.add(v128.load(TMP_M1_PTR + (rm3 + col) * 4), v128.load(TMP_M1_PTR + (rp3 + col) * 4)), w3v));
      acc2 = f32x4.add(acc2, f32x4.mul(f32x4.add(v128.load(TMP_M2_PTR + (rm3 + col) * 4), v128.load(TMP_M2_PTR + (rp3 + col) * 4)), w3v));

      acc1 = f32x4.add(acc1, f32x4.mul(f32x4.add(v128.load(TMP_M1_PTR + (rm4 + col) * 4), v128.load(TMP_M1_PTR + (rp4 + col) * 4)), w4v));
      acc2 = f32x4.add(acc2, f32x4.mul(f32x4.add(v128.load(TMP_M2_PTR + (rm4 + col) * 4), v128.load(TMP_M2_PTR + (rp4 + col) * 4)), w4v));

      v128.store(M1_PTR + dst, acc1);
      v128.store(M2_PTR + dst, acc2);
    }
  }
}

export function prefilterVarianceMoments(passes: i32): void {
  for (let p: i32 = 0; p < passes; p++) {
    blurHorizontal9Tap();
    blurVertical9Tap();
  }
}
