export const IMG_W: i32 = 128;
export const IMG_H: i32 = 96;
export const IMG_PIXELS: i32 = IMG_W * IMG_H; // 12288

// Static linear-memory buffers (zero heap allocation, 100% idempotent)
export const srcLumaPtr: usize = memory.data(IMG_PIXELS);
export const blurHorizPtr: usize = memory.data(IMG_PIXELS * 2); // u16[IMG_PIXELS]
export const blurLumaPtr: usize = memory.data(IMG_PIXELS);

@inline
function clampIdx(v: i32, limit: i32): i32 {
  if (v < 0) return 0;
  if (v >= limit) return limit - 1;
  return v;
}

/**
 * Separable 5x5 Gaussian filter using integer kernel [1, 4, 6, 4, 1] / 16 per axis
 * (total normalization / 256).
 */
export function gaussianBlur5x5(w: i32, h: i32): void {
  // Horizontal pass: srcLumaPtr (u8) -> blurHorizPtr (u16, scaled x16)
  for (let y: i32 = 0; y < h; y++) {
    const rowOff = y * w;
    for (let x: i32 = 0; x < w; x++) {
      const p0 = <i32>load<u8>(srcLumaPtr + <usize>(rowOff + clampIdx(x - 2, w)));
      const p1 = <i32>load<u8>(srcLumaPtr + <usize>(rowOff + clampIdx(x - 1, w)));
      const p2 = <i32>load<u8>(srcLumaPtr + <usize>(rowOff + x));
      const p3 = <i32>load<u8>(srcLumaPtr + <usize>(rowOff + clampIdx(x + 1, w)));
      const p4 = <i32>load<u8>(srcLumaPtr + <usize>(rowOff + clampIdx(x + 2, w)));
      const sum = p0 + (p1 << 2) + p2 * 6 + (p3 << 2) + p4;
      store<u16>(blurHorizPtr + <usize>((rowOff + x) << 1), <u16>sum);
    }
  }

  // Vertical pass: blurHorizPtr (u16) -> blurLumaPtr (u8)
  for (let y: i32 = 0; y < h; y++) {
    const r0 = clampIdx(y - 2, h) * w;
    const r1 = clampIdx(y - 1, h) * w;
    const r2 = y * w;
    const r3 = clampIdx(y + 1, h) * w;
    const r4 = clampIdx(y + 2, h) * w;
    for (let x: i32 = 0; x < w; x++) {
      const v0 = <i32>load<u16>(blurHorizPtr + <usize>((r0 + x) << 1));
      const v1 = <i32>load<u16>(blurHorizPtr + <usize>((r1 + x) << 1));
      const v2 = <i32>load<u16>(blurHorizPtr + <usize>((r2 + x) << 1));
      const v3 = <i32>load<u16>(blurHorizPtr + <usize>((r3 + x) << 1));
      const v4 = <i32>load<u16>(blurHorizPtr + <usize>((r4 + x) << 1));
      const sum = (v0 + (v1 << 2) + v2 * 6 + (v3 << 2) + v4 + 128) >> 8;
      store<u8>(blurLumaPtr + <usize>(r2 + x), <u8>(sum > 255 ? 255 : sum));
    }
  }
}
