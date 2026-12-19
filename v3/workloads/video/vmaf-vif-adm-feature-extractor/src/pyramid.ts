import { GAUSS5_W0, GAUSS5_W1, GAUSS5_W2, PLANE_TMP_PTR } from "./constants";

/**
 * Separable 5-tap Gaussian filter using Wasm 3.0 relaxed-SIMD f32x4.relaxed_madd.
 * Note: x-interior uses vectorized 4-lane relaxed FMA; border pixels clamp cleanly.
 */
export function gaussianBlur5x5Relaxed(
  srcPtr: usize,
  dstPtr: usize,
  w: i32,
  h: i32
): void {
  const vw0 = f32x4.splat(GAUSS5_W0);
  const vw1 = f32x4.splat(GAUSS5_W1);
  const vw2 = f32x4.splat(GAUSS5_W2);

  // Horizontal pass -> PLANE_TMP_PTR
  for (let y: i32 = 0; y < h; y++) {
    const sRow = srcPtr + <usize>((y * w) << 2);
    const tRow = PLANE_TMP_PTR + <usize>((y * w) << 2);

    // Left border (x = 0, 1)
    for (let x: i32 = 0; x < 2; x++) {
      let acc: f32 = 0.0;
      for (let k: i32 = -2; k <= 2; k++) {
        let sx = x + k;
        if (sx < 0) sx = 0;
        const wk = k == 0 ? GAUSS5_W2 : abs(k) == 1 ? GAUSS5_W1 : GAUSS5_W0;
        acc += load<f32>(sRow + <usize>(sx << 2)) * wk;
      }
      store<f32>(tRow + <usize>(x << 2), acc);
    }

    // Vectorized interior (x = 2 .. w - 6 step 4)
    let x: i32 = 2;
    const xLimit = w - 5;
    for (; x < xLimit; x += 4) {
      const p = sRow + <usize>(x << 2);
      const vm2 = v128.load(p - 8);
      const vm1 = v128.load(p - 4);
      const v0 = v128.load(p);
      const vp1 = v128.load(p + 4);
      const vp2 = v128.load(p + 8);

      let acc = f32x4.mul(v0, vw2);
      acc = f32x4.relaxed_madd(vm1, vw1, acc);
      acc = f32x4.relaxed_madd(vp1, vw1, acc);
      acc = f32x4.relaxed_madd(vm2, vw0, acc);
      acc = f32x4.relaxed_madd(vp2, vw0, acc);
      v128.store(tRow + <usize>(x << 2), acc);
    }

    // Right tail
    for (; x < w; x++) {
      let acc: f32 = 0.0;
      for (let k: i32 = -2; k <= 2; k++) {
        let sx = x + k;
        if (sx >= w) sx = w - 1;
        const wk = k == 0 ? GAUSS5_W2 : abs(k) == 1 ? GAUSS5_W1 : GAUSS5_W0;
        acc += load<f32>(sRow + <usize>(sx << 2)) * wk;
      }
      store<f32>(tRow + <usize>(x << 2), acc);
    }
  }

  // Vertical pass -> dstPtr (vectorized 4 columns at a time)
  const strideBytes = w << 2;
  for (let y: i32 = 0; y < h; y++) {
    const ym2 = y >= 2 ? y - 2 : 0;
    const ym1 = y >= 1 ? y - 1 : 0;
    const yp1 = y + 1 < h ? y + 1 : h - 1;
    const yp2 = y + 2 < h ? y + 2 : h - 1;

    const rM2 = PLANE_TMP_PTR + <usize>(ym2 * strideBytes);
    const rM1 = PLANE_TMP_PTR + <usize>(ym1 * strideBytes);
    const r0 = PLANE_TMP_PTR + <usize>(y * strideBytes);
    const rP1 = PLANE_TMP_PTR + <usize>(yp1 * strideBytes);
    const rP2 = PLANE_TMP_PTR + <usize>(yp2 * strideBytes);
    const dRow = dstPtr + <usize>(y * strideBytes);

    let x: i32 = 0;
    for (; x + 4 <= w; x += 4) {
      const off = <usize>(x << 2);
      let acc = f32x4.mul(v128.load(r0 + off), vw2);
      acc = f32x4.relaxed_madd(v128.load(rM1 + off), vw1, acc);
      acc = f32x4.relaxed_madd(v128.load(rP1 + off), vw1, acc);
      acc = f32x4.relaxed_madd(v128.load(rM2 + off), vw0, acc);
      acc = f32x4.relaxed_madd(v128.load(rP2 + off), vw0, acc);
      v128.store(dRow + off, acc);
    }
    for (; x < w; x++) {
      const off = <usize>(x << 2);
      const acc =
        load<f32>(r0 + off) * GAUSS5_W2 +
        (load<f32>(rM1 + off) + load<f32>(rP1 + off)) * GAUSS5_W1 +
        (load<f32>(rM2 + off) + load<f32>(rP2 + off)) * GAUSS5_W0;
      store<f32>(dRow + off, acc);
    }
  }
}

/**
 * Downsamples a blurred plane (w x h) by 2x -> (w/2 x h/2).
 */
export function downsample2x(srcPtr: usize, dstPtr: usize, w: i32, h: i32): void {
  const hw = w >> 1;
  const hh = h >> 1;
  for (let y: i32 = 0; y < hh; y++) {
    const sRow = srcPtr + <usize>(((y * 2) * w) << 2);
    const dRow = dstPtr + <usize>((y * hw) << 2);
    for (let x: i32 = 0; x < hw; x++) {
      store<f32>(dRow + <usize>(x << 2), load<f32>(sRow + <usize>((x * 2) << 2)));
    }
  }
}
