// VP8L Spatial Transforms + SIMD128 Pixel Kernels
// 0: PREDICTOR_TRANSFORM (all 14 modes 0..13)
// 1: CROSS_COLOR_TRANSFORM (green->red, green->blue, red->blue)
// 2: SUBTRACT_GREEN_TRANSFORM (SIMD128 u8x16 / i8x16)
// 3: COLOR_INDEXING_TRANSFORM (1/2/4/8-bit palette unpacking)

export const TRANSFORM_PREDICTOR: i32 = 0;
export const TRANSFORM_CROSS_COLOR: i32 = 1;
export const TRANSFORM_SUBTRACT_GREEN: i32 = 2;
export const TRANSFORM_COLOR_INDEXING: i32 = 3;

@inline
export function addPixelsBytes(a: u32, b: u32): u32 {
  const rb: u32 = ((a & 0x00ff00ff) + (b & 0x00ff00ff)) & 0x00ff00ff;
  const ag: u32 = (((a >> 8) & 0x00ff00ff) + ((b >> 8) & 0x00ff00ff)) & 0x00ff00ff;
  return rb | (ag << 8);
}

@inline
export function subPixelsBytes(a: u32, b: u32): u32 {
  const rb: u32 = (((a & 0x00ff00ff) | 0x01000100) - (b & 0x00ff00ff)) & 0x00ff00ff;
  const ag: u32 = ((((a >> 8) & 0x00ff00ff) | 0x01000100) - ((b >> 8) & 0x00ff00ff)) & 0x00ff00ff;
  return rb | (ag << 8);
}

@inline
export function average2(a: u32, b: u32): u32 {
  return (((a ^ b) & 0xfefefefe) >> 1) + (a & b);
}

@inline
function clampByte(v: i32): u32 {
  return <u32>(v < 0 ? 0 : (v > 255 ? 255 : v));
}

@inline
function clampAddSubtractFull(a: u32, b: u32, c: u32): u32 {
  const a0 = <i32>(a & 0xff) + <i32>(b & 0xff) - <i32>(c & 0xff);
  const a1 = <i32>((a >> 8) & 0xff) + <i32>((b >> 8) & 0xff) - <i32>((c >> 8) & 0xff);
  const a2 = <i32>((a >> 16) & 0xff) + <i32>((b >> 16) & 0xff) - <i32>((c >> 16) & 0xff);
  const a3 = <i32>((a >> 24) & 0xff) + <i32>((b >> 24) & 0xff) - <i32>((c >> 24) & 0xff);
  return clampByte(a0) | (clampByte(a1) << 8) | (clampByte(a2) << 16) | (clampByte(a3) << 24);
}

@inline
function clampAddSubtractHalf(a: u32, b: u32): u32 {
  const ave = average2(a, b);
  let res: u32 = 0;
  for (let shift = 0; shift < 32; shift += 8) {
    const av = <i32>((ave >> shift) & 0xff);
    const bv = <i32>((b >> shift) & 0xff);
    res |= clampByte(av + ((av - bv) >> 1)) << shift;
  }
  return res;
}

@inline
function selectPredictor(left: u32, top: u32, topLeft: u32): u32 {
  let pa = 0;
  let pb = 0;
  for (let shift = 0; shift < 32; shift += 8) {
    const l = <i32>((left >> shift) & 0xff);
    const t = <i32>((top >> shift) & 0xff);
    const tl = <i32>((topLeft >> shift) & 0xff);
    const p = l + t - tl;
    const dl = p > l ? p - l : l - p;
    const dt = p > t ? p - t : t - p;
    pa += dl;
    pb += dt;
  }
  return pa <= pb ? left : top;
}

@inline
export function evalPredictorMode(
  mode: i32,
  left: u32,
  top: u32,
  topLeft: u32,
  topRight: u32
): u32 {
  switch (mode) {
    case 0:
      return 0xff000000;
    case 1:
      return left;
    case 2:
      return top;
    case 3:
      return topRight;
    case 4:
      return topLeft;
    case 5:
      return average2(average2(left, topRight), top);
    case 6:
      return average2(left, topLeft);
    case 7:
      return average2(left, top);
    case 8:
      return average2(topLeft, top);
    case 9:
      return average2(top, topRight);
    case 10:
      return average2(average2(left, topLeft), average2(top, topRight));
    case 11:
      return selectPredictor(left, top, topLeft);
    case 12:
      return clampAddSubtractFull(left, top, topLeft);
    case 13:
      return clampAddSubtractHalf(average2(left, top), topLeft);
    default:
      return 0xff000000;
  }
}

export function applyInversePredictor(
  pixels: usize,
  width: i32,
  height: i32,
  sizeBits: i32,
  predData: usize
): void {
  const tilesPerRow = (width + (1 << sizeBits) - 1) >> sizeBits;

  // Row 0: pixel 0 predicted from 0xff000000, pixels 1..width-1 from left
  store<u32>(pixels, addPixelsBytes(load<u32>(pixels), 0xff000000));
  for (let x = 1; x < width; x++) {
    const off = <usize>(x * 4);
    const left = load<u32>(pixels + off - 4);
    store<u32>(pixels + off, addPixelsBytes(load<u32>(pixels + off), left));
  }

  for (let y = 1; y < height; y++) {
    const rowPtr = pixels + <usize>(y * width * 4);
    const prevPtr = rowPtr - <usize>(width * 4);
    // x == 0 always uses top predictor
    store<u32>(rowPtr, addPixelsBytes(load<u32>(rowPtr), load<u32>(prevPtr)));

    const tileRowOffset = (y >> sizeBits) * tilesPerRow;
    for (let x = 1; x < width; x++) {
      const mode = <i32>((load<u32>(predData + <usize>((tileRowOffset + (x >> sizeBits)) * 4)) >> 8) & 0x0f);
      const off = <usize>(x * 4);
      const left = load<u32>(rowPtr + off - 4);
      const top = load<u32>(prevPtr + off);
      const topLeft = load<u32>(prevPtr + off - 4);
      const topRight = x + 1 < width ? load<u32>(prevPtr + off + 4) : load<u32>(rowPtr);
      const pred = evalPredictorMode(mode, left, top, topLeft, topRight);
      store<u32>(rowPtr + off, addPixelsBytes(load<u32>(rowPtr + off), pred));
    }
  }
}

export function applyForwardPredictor(
  srcPixels: usize,
  dstPixels: usize,
  width: i32,
  height: i32,
  sizeBits: i32,
  predData: usize
): void {
  const tilesPerRow = (width + (1 << sizeBits) - 1) >> sizeBits;
  const tilesPerCol = (height + (1 << sizeBits) - 1) >> sizeBits;
  const blockSize = 1 << sizeBits;

  // Choose best predictor mode per tile by minimum residual energy
  for (let ty = 0; ty < tilesPerCol; ty++) {
    for (let tx = 0; tx < tilesPerRow; tx++) {
      let bestMode = 11;
      let bestScore: u32 = 0x7fffffff;
      const x0 = tx * blockSize;
      const y0 = ty * blockSize;
      const x1 = x0 + blockSize < width ? x0 + blockSize : width;
      const y1 = y0 + blockSize < height ? y0 + blockSize : height;

      for (let m = 1; m <= 13; m++) {
        let score: u32 = 0;
        for (let y = (y0 == 0 ? 1 : y0); y < y1; y++) {
          const rPtr = srcPixels + <usize>(y * width * 4);
          const pPtr = rPtr - <usize>(width * 4);
          for (let x = (x0 == 0 ? 1 : x0); x < x1; x++) {
            const off = <usize>(x * 4);
            const cur = load<u32>(rPtr + off);
            const left = load<u32>(rPtr + off - 4);
            const top = load<u32>(pPtr + off);
            const tl = load<u32>(pPtr + off - 4);
            const tr = x + 1 < width ? load<u32>(pPtr + off + 4) : load<u32>(rPtr);
            const res = subPixelsBytes(cur, evalPredictorMode(m, left, top, tl, tr));
            for (let s = 0; s < 32; s += 8) {
              const d = <i32>(<i8>((res >> s) & 0xff));
              score += <u32>(d < 0 ? -d : d);
            }
          }
        }
        if (score < bestScore) {
          bestScore = score;
          bestMode = m;
        }
      }
      store<u32>(
        predData + <usize>((ty * tilesPerRow + tx) * 4),
        0xff000000 | (<u32>bestMode << 8)
      );
    }
  }

  // Emit residuals
  store<u32>(dstPixels, subPixelsBytes(load<u32>(srcPixels), 0xff000000));
  for (let x = 1; x < width; x++) {
    const off = <usize>(x * 4);
    store<u32>(dstPixels + off, subPixelsBytes(load<u32>(srcPixels + off), load<u32>(srcPixels + off - 4)));
  }
  for (let y = 1; y < height; y++) {
    const rPtr = srcPixels + <usize>(y * width * 4);
    const pPtr = rPtr - <usize>(width * 4);
    const dPtr = dstPixels + <usize>(y * width * 4);
    store<u32>(dPtr, subPixelsBytes(load<u32>(rPtr), load<u32>(pPtr)));
    const tileRow = (y >> sizeBits) * tilesPerRow;
    for (let x = 1; x < width; x++) {
      const mode = <i32>((load<u32>(predData + <usize>((tileRow + (x >> sizeBits)) * 4)) >> 8) & 0x0f);
      const off = <usize>(x * 4);
      const left = load<u32>(rPtr + off - 4);
      const top = load<u32>(pPtr + off);
      const tl = load<u32>(pPtr + off - 4);
      const tr = x + 1 < width ? load<u32>(pPtr + off + 4) : load<u32>(rPtr);
      const pred = evalPredictorMode(mode, left, top, tl, tr);
      store<u32>(dPtr + off, subPixelsBytes(load<u32>(rPtr + off), pred));
    }
  }
}

@inline
function colorTransformDelta(colorPred: i8, color: i8): i32 {
  return (<i32>colorPred * <i32>color) >> 5;
}

export function applyInverseCrossColor(
  pixels: usize,
  width: i32,
  height: i32,
  sizeBits: i32,
  ccData: usize
): void {
  const tilesPerRow = (width + (1 << sizeBits) - 1) >> sizeBits;
  for (let y = 0; y < height; y++) {
    const tileRow = (y >> sizeBits) * tilesPerRow;
    const rowPtr = pixels + <usize>(y * width * 4);
    for (let x = 0; x < width; x++) {
      const m = load<u32>(ccData + <usize>((tileRow + (x >> sizeBits)) * 4));
      const g2r = <i8>(m & 0xff);
      const g2b = <i8>((m >> 8) & 0xff);
      const r2b = <i8>((m >> 16) & 0xff);

      const off = <usize>(x * 4);
      const argb = load<u32>(rowPtr + off);
      const g: i32 = <i32>(<i8>((argb >> 8) & 0xff));
      let r: i32 = <i32>((argb >> 16) & 0xff);
      let b: i32 = <i32>(argb & 0xff);

      r = (r + colorTransformDelta(g2r, <i8>g)) & 0xff;
      b = (b + colorTransformDelta(g2b, <i8>g)) & 0xff;
      b = (b + colorTransformDelta(r2b, <i8>r)) & 0xff;

      store<u32>(rowPtr + off, (argb & 0xff00ff00) | (<u32>r << 16) | <u32>b);
    }
  }
}

export function applyForwardCrossColor(
  pixels: usize,
  width: i32,
  height: i32,
  sizeBits: i32,
  ccData: usize
): void {
  const tilesPerRow = (width + (1 << sizeBits) - 1) >> sizeBits;
  const tilesPerCol = (height + (1 << sizeBits) - 1) >> sizeBits;
  for (let ty = 0; ty < tilesPerCol; ty++) {
    for (let tx = 0; tx < tilesPerRow; tx++) {
      // Deterministic tile multipliers (green_to_red=12, green_to_blue=8, red_to_blue=4)
      const g2r: u32 = <u32>(((tx + ty) & 1) == 0 ? 12 : 8);
      const g2b: u32 = 8;
      const r2b: u32 = 4;
      store<u32>(
        ccData + <usize>((ty * tilesPerRow + tx) * 4),
        0xff000000 | (r2b << 16) | (g2b << 8) | g2r
      );
    }
  }
  for (let y = 0; y < height; y++) {
    const tileRow = (y >> sizeBits) * tilesPerRow;
    const rowPtr = pixels + <usize>(y * width * 4);
    for (let x = 0; x < width; x++) {
      const m = load<u32>(ccData + <usize>((tileRow + (x >> sizeBits)) * 4));
      const g2r = <i8>(m & 0xff);
      const g2b = <i8>((m >> 8) & 0xff);
      const r2b = <i8>((m >> 16) & 0xff);

      const off = <usize>(x * 4);
      const argb = load<u32>(rowPtr + off);
      const g: i8 = <i8>((argb >> 8) & 0xff);
      const rOrig: i32 = <i32>((argb >> 16) & 0xff);
      let b: i32 = <i32>(argb & 0xff);

      const rNew = (rOrig - colorTransformDelta(g2r, g)) & 0xff;
      b = (b - colorTransformDelta(r2b, <i8>rOrig)) & 0xff;
      b = (b - colorTransformDelta(g2b, g)) & 0xff;
      store<u32>(rowPtr + off, (argb & 0xff00ff00) | (<u32>rNew << 16) | <u32>b);
    }
  }
}

// SIMD128 Inverse Subtract-Green Transform: processes 4 RGBA/BGRA-ordered u32 pixels per v128!
// Pixel memory layout (little-endian u32 ARGB = [B, G, R, A]):
// Add byte 1 (G) to bytes 0 (B) and 2 (R), keeping G and A unchanged.
export function applyInverseSubtractGreenSIMD(pixels: usize, numPixels: i32): void {
  const zero = i8x16.splat(0);
  let i = 0;
  for (; i + 4 <= numPixels; i += 4) {
    const ptr = pixels + <usize>(i * 4);
    const v = v128.load(ptr);
    // Shuffle broadcasts each pixel's G byte (indices 1, 5, 9, 13) into its B and R slots, and 0 into G and A slots!
    // Indices >= 16 select from second vector (`zero` = 0).
    const gBroadcast = i8x16.shuffle(
      v,
      zero,
      1, 16, 1, 16,
      5, 16, 5, 16,
      9, 16, 9, 16,
      13, 16, 13, 16
    );
    v128.store(ptr, i8x16.add(v, gBroadcast));
  }
  for (; i < numPixels; i++) {
    const ptr = pixels + <usize>(i * 4);
    const argb = load<u32>(ptr);
    const g = (argb >> 8) & 0xff;
    const r = ((argb >> 16) + g) & 0xff;
    const b = (argb + g) & 0xff;
    store<u32>(ptr, (argb & 0xff00ff00) | (r << 16) | b);
  }
}

export function applyForwardSubtractGreenSIMD(pixels: usize, numPixels: i32): void {
  const zero = i8x16.splat(0);
  let i = 0;
  for (; i + 4 <= numPixels; i += 4) {
    const ptr = pixels + <usize>(i * 4);
    const v = v128.load(ptr);
    const gBroadcast = i8x16.shuffle(
      v,
      zero,
      1, 16, 1, 16,
      5, 16, 5, 16,
      9, 16, 9, 16,
      13, 16, 13, 16
    );
    v128.store(ptr, i8x16.sub(v, gBroadcast));
  }
  for (; i < numPixels; i++) {
    const ptr = pixels + <usize>(i * 4);
    const argb = load<u32>(ptr);
    const g = (argb >> 8) & 0xff;
    const r = ((argb >> 16) - g) & 0xff;
    const b = (argb - g) & 0xff;
    store<u32>(ptr, (argb & 0xff00ff00) | (r << 16) | b);
  }
}

// Color-Indexing Palette Transform: unpacks 1/2/4/8-bit packed pixel indices back to full width
export function applyInverseColorIndexing(
  pixels: usize,
  packedWidth: i32,
  origWidth: i32,
  height: i32,
  palette: usize,
  paletteSize: i32,
  scratchOut: usize
): void {
  let widthBits = 0;
  if (paletteSize <= 2) widthBits = 3;
  else if (paletteSize <= 4) widthBits = 2;
  else if (paletteSize <= 16) widthBits = 1;

  if (widthBits == 0) {
    // 8-bit indices (1 pixel per entry)
    const n = origWidth * height;
    for (let i = 0; i < n; i++) {
      const idx = <i32>((load<u32>(pixels + <usize>(i * 4)) >> 8) & 0xff);
      const col = idx < paletteSize ? load<u32>(palette + <usize>(idx * 4)) : 0;
      store<u32>(scratchOut + <usize>(i * 4), col);
    }
    memory.copy(pixels, scratchOut, <usize>(n * 4));
    return;
  }

  const bitsPerPixel = 8 >> widthBits;
  const pixelsPerEntry = 1 << widthBits;
  const mask = (1 << bitsPerPixel) - 1;

  for (let y = 0; y < height; y++) {
    const srcRow = pixels + <usize>(y * packedWidth * 4);
    const dstRow = scratchOut + <usize>(y * origWidth * 4);
    let x = 0;
    for (let px = 0; px < packedWidth && x < origWidth; px++) {
      let packed = <i32>((load<u32>(srcRow + <usize>(px * 4)) >> 8) & 0xff);
      for (let k = 0; k < pixelsPerEntry && x < origWidth; k++) {
        const idx = packed & mask;
        const col = idx < paletteSize ? load<u32>(palette + <usize>(idx * 4)) : 0;
        store<u32>(dstRow + <usize>(x * 4), col);
        packed >>= bitsPerPixel;
        x++;
      }
    }
  }
  memory.copy(pixels, scratchOut, <usize>(origWidth * height * 4));
}

// SIMD128 Exact Pixel Buffer Verification
export function verifyBuffersEqualSIMD(a: usize, b: usize, numPixels: i32): i32 {
  let i = 0;
  for (; i + 4 <= numPixels; i += 4) {
    const va = v128.load(a + <usize>(i * 4));
    const vb = v128.load(b + <usize>(i * 4));
    if (!i8x16.all_true(i8x16.eq(va, vb))) {
      return i + 1;
    }
  }
  for (; i < numPixels; i++) {
    if (load<u32>(a + <usize>(i * 4)) != load<u32>(b + <usize>(i * 4))) {
      return i + 1;
    }
  }
  return 0;
}
