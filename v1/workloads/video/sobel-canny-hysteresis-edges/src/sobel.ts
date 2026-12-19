import { IMG_PIXELS, blurLumaPtr } from "./gaussian";

// Sobel gradient magnitude (u16) and quantized angle sector (u8: 0,1,2,3)
export const gradMagPtr: usize = memory.data(IMG_PIXELS * 2); // u16[IMG_PIXELS]
export const gradDirPtr: usize = memory.data(IMG_PIXELS);     // u8[IMG_PIXELS]

@inline
function isqrt32(n: u32): u32 {
  if (n == 0) return 0;
  let x: u32 = n;
  let y: u32 = (x + 1) >> 1;
  while (y < x) {
    x = y;
    y = (x + n / x) >> 1;
  }
  return x;
}

/**
 * Quantizes gradient direction (gx, gy) into 4 sectors:
 *   0: 0 deg   (horizontal gradient -> vertical edge)
 *   1: 45 deg  (NE-SW diagonal)
 *   2: 90 deg  (vertical gradient -> horizontal edge)
 *   3: 135 deg (NW-SE diagonal)
 * Uses exact integer tan(22.5 deg) = 0.41421356 and tan(67.5 deg) = 2.41421356 approximations.
 */
@inline
function quantizeAngle(gx: i32, gy: i32): u8 {
  const ax: i32 = gx < 0 ? -gx : gx;
  const ay: i32 = gy < 0 ? -gy : gy;
  const ay1000: i32 = ay * 1000;

  if (ay1000 <= ax * 414) {
    return 0; // near 0 deg
  }
  if (ay1000 >= ax * 2414) {
    return 2; // near 90 deg
  }
  // Diagonal: check whether signs of gx and gy match
  return ((gx ^ gy) >= 0) ? 1 : 3;
}

/**
 * Computes 3x3 Sobel gradients on blurLumaPtr -> gradMagPtr, gradDirPtr.
 */
export function computeSobelGradients(w: i32, h: i32): void {
  // Zero borders
  for (let x: i32 = 0; x < w; x++) {
    store<u16>(gradMagPtr + <usize>(x << 1), 0);
    store<u8>(gradDirPtr + <usize>x, 0);
    const bot = (h - 1) * w + x;
    store<u16>(gradMagPtr + <usize>(bot << 1), 0);
    store<u8>(gradDirPtr + <usize>bot, 0);
  }
  for (let y: i32 = 0; y < h; y++) {
    const left = y * w;
    const right = left + w - 1;
    store<u16>(gradMagPtr + <usize>(left << 1), 0);
    store<u8>(gradDirPtr + <usize>left, 0);
    store<u16>(gradMagPtr + <usize>(right << 1), 0);
    store<u8>(gradDirPtr + <usize>right, 0);
  }

  for (let y: i32 = 1; y < h - 1; y++) {
    const rPrev = (y - 1) * w;
    const rCurr = y * w;
    const rNext = (y + 1) * w;

    for (let x: i32 = 1; x < w - 1; x++) {
      const p00 = <i32>load<u8>(blurLumaPtr + <usize>(rPrev + x - 1));
      const p01 = <i32>load<u8>(blurLumaPtr + <usize>(rPrev + x));
      const p02 = <i32>load<u8>(blurLumaPtr + <usize>(rPrev + x + 1));
      const p10 = <i32>load<u8>(blurLumaPtr + <usize>(rCurr + x - 1));
      const p12 = <i32>load<u8>(blurLumaPtr + <usize>(rCurr + x + 1));
      const p20 = <i32>load<u8>(blurLumaPtr + <usize>(rNext + x - 1));
      const p21 = <i32>load<u8>(blurLumaPtr + <usize>(rNext + x));
      const p22 = <i32>load<u8>(blurLumaPtr + <usize>(rNext + x + 1));

      const gx: i32 = (p02 + (p12 << 1) + p22) - (p00 + (p10 << 1) + p20);
      const gy: i32 = (p20 + (p21 << 1) + p22) - (p00 + (p01 << 1) + p02);

      const magSq: u32 = <u32>(gx * gx + gy * gy);
      const mag: u32 = isqrt32(magSq);
      const idx = rCurr + x;
      store<u16>(gradMagPtr + <usize>(idx << 1), <u16>(mag > 65535 ? 65535 : mag));
      store<u8>(gradDirPtr + <usize>idx, quantizeAngle(gx, gy));
    }
  }
}
