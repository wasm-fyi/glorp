@inline
function clampU8(v: i32): u32 {
  if (v < 0) return 0;
  if (v > 255) return 255;
  return <u32>v;
}

// Swap R and B channels (bits 0..7 and 16..23) preserving G and A across arbitrary strides
export function swizzleRgbaBgraStride(
  srcPtr: usize,
  srcStride: i32,
  dstPtr: usize,
  dstStride: i32,
  width: i32,
  height: i32
): void {
  for (let y: i32 = 0; y < height; y++) {
    let sp: usize = srcPtr + <usize>(y * srcStride);
    let dp: usize = dstPtr + <usize>(y * dstStride);
    for (let x: i32 = 0; x < width; x++) {
      const px: u32 = load<u32>(sp);
      const swapped: u32 =
        (px & 0xFF00FF00) |
        ((px & 0x000000FF) << 16) |
        ((px & 0x00FF0000) >> 16);
      store<u32>(dp, swapped);
      sp += 4;
      dp += 4;
    }
  }
}

export function rgbaToRgb565Stride(
  srcPtr: usize,
  srcStride: i32,
  dstPtr: usize,
  dstStride: i32,
  width: i32,
  height: i32
): void {
  for (let y: i32 = 0; y < height; y++) {
    let sp: usize = srcPtr + <usize>(y * srcStride);
    let dp: usize = dstPtr + <usize>(y * dstStride);
    for (let x: i32 = 0; x < width; x++) {
      const px: u32 = load<u32>(sp);
      const r: u32 = (px & 0xFF) >> 3;
      const g: u32 = ((px >> 8) & 0xFF) >> 2;
      const b: u32 = ((px >> 16) & 0xFF) >> 3;
      const packed: u16 = <u16>((r << 11) | (g << 5) | b);
      store<u16>(dp, packed);
      sp += 4;
      dp += 2;
    }
  }
}

export function rgb565ToRgbaStride(
  srcPtr: usize,
  srcStride: i32,
  dstPtr: usize,
  dstStride: i32,
  width: i32,
  height: i32
): void {
  for (let y: i32 = 0; y < height; y++) {
    let sp: usize = srcPtr + <usize>(y * srcStride);
    let dp: usize = dstPtr + <usize>(y * dstStride);
    for (let x: i32 = 0; x < width; x++) {
      const p: u32 = <u32>load<u16>(sp);
      const r5: u32 = (p >> 11) & 0x1F;
      const g6: u32 = (p >> 5) & 0x3F;
      const b5: u32 = p & 0x1F;
      const r: u32 = (r5 << 3) | (r5 >> 2);
      const g: u32 = (g6 << 2) | (g6 >> 4);
      const b: u32 = (b5 << 3) | (b5 >> 2);
      store<u32>(dp, r | (g << 8) | (b << 16) | 0xFF000000);
      sp += 2;
      dp += 4;
    }
  }
}

// UYVY packed 4:2:2 [U0, Y0, V0, Y1] -> canonical RGBA8888 (BT.601 full-swing)
export function uyvyToRgbaStride(
  srcPtr: usize,
  srcStride: i32,
  dstPtr: usize,
  dstStride: i32,
  width: i32,
  height: i32
): void {
  const pairs: i32 = width >> 1;
  for (let y: i32 = 0; y < height; y++) {
    let sp: usize = srcPtr + <usize>(y * srcStride);
    let dp: usize = dstPtr + <usize>(y * dstStride);
    for (let p: i32 = 0; p < pairs; p++) {
      const macro: u32 = load<u32>(sp);
      const u: i32 = <i32>(macro & 0xFF) - 128;
      const y0: i32 = <i32>((macro >> 8) & 0xFF);
      const v: i32 = <i32>((macro >> 16) & 0xFF) - 128;
      const y1: i32 = <i32>((macro >> 24) & 0xFF);

      const rv: i32 = (359 * v + 128) >> 8;
      const guv: i32 = (88 * u + 183 * v + 128) >> 8;
      const bu: i32 = (454 * u + 128) >> 8;

      const r0: u32 = clampU8(y0 + rv);
      const g0: u32 = clampU8(y0 - guv);
      const b0: u32 = clampU8(y0 + bu);
      store<u32>(dp, r0 | (g0 << 8) | (b0 << 16) | 0xFF000000);

      const r1: u32 = clampU8(y1 + rv);
      const g1: u32 = clampU8(y1 - guv);
      const b1: u32 = clampU8(y1 + bu);
      store<u32>(dp + 4, r1 | (g1 << 8) | (b1 << 16) | 0xFF000000);

      sp += 4;
      dp += 8;
    }
  }
}

export function rgbaToI420Stride(
  srcPtr: usize,
  srcStride: i32,
  yPtr: usize,
  yStride: i32,
  uPtr: usize,
  vPtr: usize,
  uvStride: i32,
  width: i32,
  height: i32
): void {
  const halfW: i32 = width >> 1;
  const halfH: i32 = height >> 1;

  for (let by: i32 = 0; by < halfH; by++) {
    const sy0: usize = srcPtr + <usize>((by * 2) * srcStride);
    const sy1: usize = sy0 + <usize>srcStride;
    const dy0: usize = yPtr + <usize>((by * 2) * yStride);
    const dy1: usize = dy0 + <usize>yStride;
    const du: usize = uPtr + <usize>(by * uvStride);
    const dv: usize = vPtr + <usize>(by * uvStride);

    for (let bx: i32 = 0; bx < halfW; bx++) {
      const xOff: usize = <usize>(bx * 8);
      const p00: u32 = load<u32>(sy0 + xOff);
      const p01: u32 = load<u32>(sy0 + xOff + 4);
      const p10: u32 = load<u32>(sy1 + xOff);
      const p11: u32 = load<u32>(sy1 + xOff + 4);

      const r00: i32 = <i32>(p00 & 0xFF), g00: i32 = <i32>((p00 >> 8) & 0xFF), b00: i32 = <i32>((p00 >> 16) & 0xFF);
      const r01: i32 = <i32>(p01 & 0xFF), g01: i32 = <i32>((p01 >> 8) & 0xFF), b01: i32 = <i32>((p01 >> 16) & 0xFF);
      const r10: i32 = <i32>(p10 & 0xFF), g10: i32 = <i32>((p10 >> 8) & 0xFF), b10: i32 = <i32>((p10 >> 16) & 0xFF);
      const r11: i32 = <i32>(p11 & 0xFF), g11: i32 = <i32>((p11 >> 8) & 0xFF), b11: i32 = <i32>((p11 >> 16) & 0xFF);

      const y00: u32 = clampU8((77 * r00 + 150 * g00 + 29 * b00 + 128) >> 8);
      const y01: u32 = clampU8((77 * r01 + 150 * g01 + 29 * b01 + 128) >> 8);
      const y10: u32 = clampU8((77 * r10 + 150 * g10 + 29 * b10 + 128) >> 8);
      const y11: u32 = clampU8((77 * r11 + 150 * g11 + 29 * b11 + 128) >> 8);

      const yIdx: usize = <usize>(bx * 2);
      store<u8>(dy0 + yIdx, <u8>y00);
      store<u8>(dy0 + yIdx + 1, <u8>y01);
      store<u8>(dy1 + yIdx, <u8>y10);
      store<u8>(dy1 + yIdx + 1, <u8>y11);

      const rAvg: i32 = (r00 + r01 + r10 + r11 + 2) >> 2;
      const gAvg: i32 = (g00 + g01 + g10 + g11 + 2) >> 2;
      const bAvg: i32 = (b00 + b01 + b10 + b11 + 2) >> 2;
      const uVal: u32 = clampU8(((-43 * rAvg - 85 * gAvg + 128 * bAvg + 128) >> 8) + 128);
      const vVal: u32 = clampU8(((128 * rAvg - 107 * gAvg - 21 * bAvg + 128) >> 8) + 128);

      store<u8>(du + <usize>bx, <u8>uVal);
      store<u8>(dv + <usize>bx, <u8>vVal);
    }
  }
}

export function i420ToRgbaStride(
  yPtr: usize,
  yStride: i32,
  uPtr: usize,
  vPtr: usize,
  uvStride: i32,
  dstPtr: usize,
  dstStride: i32,
  width: i32,
  height: i32
): void {
  const halfW: i32 = width >> 1;
  const halfH: i32 = height >> 1;

  for (let by: i32 = 0; by < halfH; by++) {
    const sy0: usize = yPtr + <usize>((by * 2) * yStride);
    const sy1: usize = sy0 + <usize>yStride;
    const su: usize = uPtr + <usize>(by * uvStride);
    const sv: usize = vPtr + <usize>(by * uvStride);
    const d0: usize = dstPtr + <usize>((by * 2) * dstStride);
    const d1: usize = d0 + <usize>dstStride;

    for (let bx: i32 = 0; bx < halfW; bx++) {
      const u: i32 = <i32>load<u8>(su + <usize>bx) - 128;
      const v: i32 = <i32>load<u8>(sv + <usize>bx) - 128;
      const rv: i32 = (359 * v + 128) >> 8;
      const guv: i32 = (88 * u + 183 * v + 128) >> 8;
      const bu: i32 = (454 * u + 128) >> 8;

      const yIdx: usize = <usize>(bx * 2);
      const xOff: usize = <usize>(bx * 8);

      const y00: i32 = <i32>load<u8>(sy0 + yIdx);
      const y01: i32 = <i32>load<u8>(sy0 + yIdx + 1);
      const y10: i32 = <i32>load<u8>(sy1 + yIdx);
      const y11: i32 = <i32>load<u8>(sy1 + yIdx + 1);

      store<u32>(d0 + xOff,     clampU8(y00 + rv) | (clampU8(y00 - guv) << 8) | (clampU8(y00 + bu) << 16) | 0xFF000000);
      store<u32>(d0 + xOff + 4, clampU8(y01 + rv) | (clampU8(y01 - guv) << 8) | (clampU8(y01 + bu) << 16) | 0xFF000000);
      store<u32>(d1 + xOff,     clampU8(y10 + rv) | (clampU8(y10 - guv) << 8) | (clampU8(y10 + bu) << 16) | 0xFF000000);
      store<u32>(d1 + xOff + 4, clampU8(y11 + rv) | (clampU8(y11 - guv) << 8) | (clampU8(y11 + bu) << 16) | 0xFF000000);
    }
  }
}
