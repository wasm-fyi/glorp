// Global Otsu inter-class variance thresholding and Sauvola integral-image adaptive binarization.

export const MAX_W: i32 = 160;
export const MAX_H: i32 = 120;
const SAT_STRIDE: i32 = MAX_W + 1;
const SAT_COUNT: i32 = (MAX_W + 1) * (MAX_H + 1);

const histBuf: usize = memory.data(256 * 4);
const intSumBuf: usize = memory.data(SAT_COUNT * 8);
const intSqBuf: usize = memory.data(SAT_COUNT * 8);

export function otsuThreshold(srcPtr: usize, dstPtr: usize, w: i32, h: i32): i32 {
  const totalPixels: i32 = w * h;

  for (let i: i32 = 0; i < 256; i++) {
    store<i32>(histBuf + ((i as usize) << 2), 0);
  }

  for (let i: i32 = 0; i < totalPixels; i++) {
    const v = load<u8>(srcPtr + (i as usize)) as i32;
    const hOff = histBuf + ((v as usize) << 2);
    store<i32>(hOff, load<i32>(hOff) + 1);
  }

  let totalSum: f64 = 0.0;
  for (let t: i32 = 0; t < 256; t++) {
    const cnt = load<i32>(histBuf + ((t as usize) << 2)) as f64;
    totalSum += (t as f64) * cnt;
  }

  let sumB: f64 = 0.0;
  let wB: i32 = 0;
  let maxVar: f64 = -1.0;
  let bestThresh: i32 = 0;

  for (let t: i32 = 0; t < 256; t++) {
    const hVal = load<i32>(histBuf + ((t as usize) << 2));
    wB += hVal;
    if (wB === 0) continue;

    const wF = totalPixels - wB;
    if (wF === 0) break;

    sumB += (t as f64) * (hVal as f64);

    const mB = sumB / (wB as f64);
    const mF = (totalSum - sumB) / (wF as f64);
    const diff = mB - mF;
    const varBetween = (wB as f64) * (wF as f64) * diff * diff;

    if (varBetween > maxVar) {
      maxVar = varBetween;
      bestThresh = t;
    }
  }

  for (let i: i32 = 0; i < totalPixels; i++) {
    const v = load<u8>(srcPtr + (i as usize)) as i32;
    store<u8>(dstPtr + (i as usize), v > bestThresh ? 255 : 0);
  }

  return bestThresh;
}

export function buildIntegralTables(srcPtr: usize, w: i32, h: i32): void {
  const stride = w + 1;

  // Clear top row and left column of both summed-area tables
  for (let x: i32 = 0; x <= w; x++) {
    store<u64>(intSumBuf + ((x as usize) << 3), 0);
    store<u64>(intSqBuf + ((x as usize) << 3), 0);
  }
  for (let y: i32 = 1; y <= h; y++) {
    const off = ((y * stride) as usize) << 3;
    store<u64>(intSumBuf + off, 0);
    store<u64>(intSqBuf + off, 0);
  }

  for (let y: i32 = 1; y <= h; y++) {
    let rowSum: u64 = 0;
    let rowSq: u64 = 0;
    const srcRow = (y - 1) * w;
    const satRow = y * stride;
    const prevRow = (y - 1) * stride;

    for (let x: i32 = 1; x <= w; x++) {
      const px = load<u8>(srcPtr + ((srcRow + x - 1) as usize)) as u64;
      rowSum += px;
      rowSq += px * px;

      const curOff = ((satRow + x) as usize) << 3;
      const aboveOff = ((prevRow + x) as usize) << 3;
      store<u64>(intSumBuf + curOff, rowSum + load<u64>(intSumBuf + aboveOff));
      store<u64>(intSqBuf + curOff, rowSq + load<u64>(intSqBuf + aboveOff));
    }
  }
}

export function sauvolaThreshold(
  srcPtr: usize,
  dstPtr: usize,
  w: i32,
  h: i32,
  radius: i32,
  k: f64,
  rDynamic: f64
): i32 {
  const stride = w + 1;
  let fgDarkCount: i32 = 0;

  for (let y: i32 = 0; y < h; y++) {
    let y0 = y - radius;
    if (y0 < 0) y0 = 0;
    let y1 = y + radius;
    if (y1 >= h) y1 = h - 1;

    const r0 = y0 * stride;
    const r1 = (y1 + 1) * stride;
    const dy = y1 - y0 + 1;

    for (let x: i32 = 0; x < w; x++) {
      let x0 = x - radius;
      if (x0 < 0) x0 = 0;
      let x1 = x + radius;
      if (x1 >= w) x1 = w - 1;

      const area = (dy * (x1 - x0 + 1)) as f64;

      const aOff = ((r0 + x0) as usize) << 3;
      const bOff = ((r0 + x1 + 1) as usize) << 3;
      const cOff = ((r1 + x0) as usize) << 3;
      const dOff = ((r1 + x1 + 1) as usize) << 3;

      const s = (load<u64>(intSumBuf + dOff) -
        load<u64>(intSumBuf + bOff) -
        load<u64>(intSumBuf + cOff) +
        load<u64>(intSumBuf + aOff)) as f64;

      const s2 = (load<u64>(intSqBuf + dOff) -
        load<u64>(intSqBuf + bOff) -
        load<u64>(intSqBuf + cOff) +
        load<u64>(intSqBuf + aOff)) as f64;

      const mean = s / area;
      let variance = s2 / area - mean * mean;
      if (variance < 0.0) variance = 0.0;
      const stddev = Math.sqrt(variance);

      const thresh = mean * (1.0 + k * (stddev / rDynamic - 1.0));
      const idx = (y * w + x) as usize;
      const px = load<u8>(srcPtr + idx) as f64;

      if (px > thresh) {
        store<u8>(dstPtr + idx, 255);
      } else {
        store<u8>(dstPtr + idx, 0);
        fgDarkCount++;
      }
    }
  }

  return fgDarkCount;
}
