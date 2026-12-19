export const CODE_INSIDE: u8 = 0;
export const CODE_LEFT: u8 = 1;
export const CODE_RIGHT: u8 = 2;
export const CODE_BOTTOM: u8 = 4;
export const CODE_TOP: u8 = 8;

export const MAX_SEGMENTS: i32 = 1024;

// Static linear-memory buffers (zero dynamic heap growth across repeated calls)
// Segment layout: 4 * f64 (32 bytes) per segment: [x0, y0, x1, y1]
const segInBuf: usize = memory.data(32 * 1024);
const segOutBuf: usize = memory.data(32 * 1024);
// Packed 4-bit endpoint outcodes: byte i stores (code0 | (code1 << 4))
const packedCodesBuf: usize = memory.data(1024);
// Status byte per segment: 0 = rejected, 1 = trivial accept, 2 = clipped accept
const statusBuf: usize = memory.data(1024);

@inline
export function computeOutcode(
  x: f64,
  y: f64,
  xmin: f64,
  ymin: f64,
  xmax: f64,
  ymax: f64
): u8 {
  let code: u8 = CODE_INSIDE;
  if (x < xmin) code |= CODE_LEFT;
  else if (x > xmax) code |= CODE_RIGHT;
  if (y < ymin) code |= CODE_BOTTOM;
  else if (y > ymax) code |= CODE_TOP;
  return code;
}

@inline
export function setSegment(idx: i32, x0: f64, y0: f64, x1: f64, y1: f64): void {
  const base = segInBuf + (<usize>idx << 5);
  store<f64>(base, x0);
  store<f64>(base + 8, y0);
  store<f64>(base + 16, x1);
  store<f64>(base + 24, y1);
}

@inline
export function getOutX0(idx: i32): f64 {
  return load<f64>(segOutBuf + (<usize>idx << 5));
}

@inline
export function getOutY0(idx: i32): f64 {
  return load<f64>(segOutBuf + (<usize>idx << 5) + 8);
}

@inline
export function getOutX1(idx: i32): f64 {
  return load<f64>(segOutBuf + (<usize>idx << 5) + 16);
}

@inline
export function getOutY1(idx: i32): f64 {
  return load<f64>(segOutBuf + (<usize>idx << 5) + 24);
}

@inline
export function getStatus(idx: i32): u8 {
  return load<u8>(statusBuf + <usize>idx);
}

export let statTrivialAccept: i32 = 0;
export let statTrivialReject: i32 = 0;
export let statClippedAccept: i32 = 0;
export let statClippedReject: i32 = 0;
export let statIterations: i32 = 0;

export function clipBatch(
  count: i32,
  xmin: f64,
  ymin: f64,
  xmax: f64,
  ymax: f64
): void {
  statTrivialAccept = 0;
  statTrivialReject = 0;
  statClippedAccept = 0;
  statClippedReject = 0;
  statIterations = 0;

  // Pass 1: compute packed 4-bit endpoint outcodes into packedCodesBuf
  for (let i: i32 = 0; i < count; i++) {
    const base = segInBuf + (<usize>i << 5);
    const x0 = load<f64>(base);
    const y0 = load<f64>(base + 8);
    const x1 = load<f64>(base + 16);
    const y1 = load<f64>(base + 24);
    const c0 = computeOutcode(x0, y0, xmin, ymin, xmax, ymax);
    const c1 = computeOutcode(x1, y1, xmin, ymin, xmax, ymax);
    store<u8>(packedCodesBuf + <usize>i, c0 | (c1 << 4));
  }

  // Pass 2: Cohen-Sutherland intersection and clipping using packed bitmasks
  for (let i: i32 = 0; i < count; i++) {
    const packed = load<u8>(packedCodesBuf + <usize>i);
    let c0: u8 = packed & 0x0f;
    let c1: u8 = (packed >>> 4) & 0x0f;

    if ((c0 | c1) == 0) {
      const inBase = segInBuf + (<usize>i << 5);
      const outBase = segOutBuf + (<usize>i << 5);
      store<f64>(outBase, load<f64>(inBase));
      store<f64>(outBase + 8, load<f64>(inBase + 8));
      store<f64>(outBase + 16, load<f64>(inBase + 16));
      store<f64>(outBase + 24, load<f64>(inBase + 24));
      store<u8>(statusBuf + <usize>i, 1);
      statTrivialAccept++;
      continue;
    }

    if ((c0 & c1) != 0) {
      store<u8>(statusBuf + <usize>i, 0);
      statTrivialReject++;
      continue;
    }

    const inBase = segInBuf + (<usize>i << 5);
    let x0 = load<f64>(inBase);
    let y0 = load<f64>(inBase + 8);
    let x1 = load<f64>(inBase + 16);
    let y1 = load<f64>(inBase + 24);
    let accepted = false;

    for (let step: i32 = 0; step < 8; step++) {
      statIterations++;
      if ((c0 | c1) == 0) {
        accepted = true;
        break;
      }
      if ((c0 & c1) != 0) {
        accepted = false;
        break;
      }

      const out = c0 != 0 ? c0 : c1;
      let x: f64 = 0.0;
      let y: f64 = 0.0;

      if ((out & CODE_TOP) != 0) {
        x = x0 + ((x1 - x0) * (ymax - y0)) / (y1 - y0);
        y = ymax;
      } else if ((out & CODE_BOTTOM) != 0) {
        x = x0 + ((x1 - x0) * (ymin - y0)) / (y1 - y0);
        y = ymin;
      } else if ((out & CODE_RIGHT) != 0) {
        y = y0 + ((y1 - y0) * (xmax - x0)) / (x1 - x0);
        x = xmax;
      } else {
        y = y0 + ((y1 - y0) * (xmin - x0)) / (x1 - x0);
        x = xmin;
      }

      if (out == c0) {
        x0 = x;
        y0 = y;
        c0 = computeOutcode(x0, y0, xmin, ymin, xmax, ymax);
      } else {
        x1 = x;
        y1 = y;
        c1 = computeOutcode(x1, y1, xmin, ymin, xmax, ymax);
      }
    }

    if (accepted) {
      const outBase = segOutBuf + (<usize>i << 5);
      store<f64>(outBase, x0);
      store<f64>(outBase + 8, y0);
      store<f64>(outBase + 16, x1);
      store<f64>(outBase + 24, y1);
      store<u8>(statusBuf + <usize>i, 2);
      statClippedAccept++;
    } else {
      store<u8>(statusBuf + <usize>i, 0);
      statClippedReject++;
    }
  }
}
