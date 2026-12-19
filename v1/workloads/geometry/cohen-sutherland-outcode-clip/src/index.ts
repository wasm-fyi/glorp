import {
  MAX_SEGMENTS,
  clipBatch,
  getOutX0,
  getOutX1,
  getOutY0,
  getOutY1,
  getStatus,
  setSegment,
  statClippedAccept,
  statClippedReject,
  statIterations,
  statTrivialAccept,
  statTrivialReject,
} from "./clipper";

@inline
function fnv1a64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

@inline
function quant(v: f64): u64 {
  const s = v * 1000000.0;
  const q: i64 = s >= 0.0 ? <i64>(s + 0.5) : <i64>(s - 0.5);
  return <u64>q;
}

@inline
function absF64(x: f64): f64 {
  return x < 0.0 ? -x : x;
}

function verifyKnownSegments(): bool {
  // Viewport [0, 0] .. [100, 100]
  // 0: fully inside
  setSegment(0, 10.0, 20.0, 80.0, 90.0);
  // 1: trivially rejected (above ymax)
  setSegment(1, 10.0, 120.0, 80.0, 150.0);
  // 2: diagonal crossing left & top -> clips to (0, 50) .. (50, 100)
  setSegment(2, -50.0, 0.0, 100.0, 150.0);
  // 3: crosses corner outside box (different outcodes, clipped then rejected)
  setSegment(3, -10.0, 95.0, 5.0, 110.0);
  // 4: spans entire box horizontally at y=50
  setSegment(4, -20.0, 50.0, 140.0, 50.0);

  clipBatch(5, 0.0, 0.0, 100.0, 100.0);

  if (getStatus(0) != 1) return false;
  if (getStatus(1) != 0) return false;
  if (getStatus(2) != 2) return false;
  if (
    absF64(getOutX0(2) - 0.0) > 1e-9 ||
    absF64(getOutY0(2) - 50.0) > 1e-9 ||
    absF64(getOutX1(2) - 50.0) > 1e-9 ||
    absF64(getOutY1(2) - 100.0) > 1e-9
  ) {
    return false;
  }
  if (getStatus(3) != 0) return false;
  if (getStatus(4) != 2) return false;
  if (
    absF64(getOutX0(4) - 0.0) > 1e-9 ||
    absF64(getOutX1(4) - 100.0) > 1e-9 ||
    absF64(getOutY0(4) - 50.0) > 1e-9
  ) {
    return false;
  }
  if (
    statTrivialAccept != 1 ||
    statTrivialReject != 1 ||
    statClippedAccept != 2 ||
    statClippedReject != 1
  ) {
    return false;
  }
  return true;
}

function generateCorpus(): void {
  let rng: u64 = 0x517cc1b727220a95;
  for (let i: i32 = 0; i < MAX_SEGMENTS; i++) {
    rng ^= rng << 13;
    rng ^= rng >>> 7;
    rng ^= rng << 17;
    const x0 = <f64>(<i32>(rng & 0xffff) - 32768) / 160.0;
    const y0 = <f64>(<i32>((rng >>> 16) & 0xffff) - 32768) / 160.0;
    const x1 = <f64>(<i32>((rng >>> 32) & 0xffff) - 32768) / 160.0;
    const y1 = <f64>(<i32>((rng >>> 48) & 0xffff) - 32768) / 160.0;
    setSegment(i, x0, y0, x1, y1);
  }
}

export function benchmark(): u64 {
  if (!verifyKnownSegments()) {
    return 0xDEAD0001;
  }

  generateCorpus();

  let acc: u64 = 14695981039346656037;

  // Clip the 1024-segment vector scene against 6 camera/tile viewports
  for (let vp: i32 = 0; vp < 6; vp++) {
    const cx = <f64>(vp - 2) * 35.0;
    const cy = <f64>((vp % 3) - 1) * 30.0;
    const hw = 45.0 + <f64>(vp % 3) * 20.0;
    const hh = 38.0 + <f64>((vp + 1) % 3) * 18.0;
    const xmin = cx - hw;
    const ymin = cy - hh;
    const xmax = cx + hw;
    const ymax = cy + hh;

    clipBatch(MAX_SEGMENTS, xmin, ymin, xmax, ymax);

    acc = fnv1a64(acc, <u64>statTrivialAccept);
    acc = fnv1a64(acc, <u64>statTrivialReject);
    acc = fnv1a64(acc, <u64>statClippedAccept);
    acc = fnv1a64(acc, <u64>statClippedReject);
    acc = fnv1a64(acc, <u64>statIterations);

    for (let i: i32 = 0; i < MAX_SEGMENTS; i++) {
      const st = getStatus(i);
      if (st != 0) {
        const ox0 = getOutX0(i);
        const oy0 = getOutY0(i);
        const ox1 = getOutX1(i);
        const oy1 = getOutY1(i);
        // Verify clipped endpoints lie strictly within viewport bounds
        if (
          ox0 < xmin - 1e-9 ||
          ox0 > xmax + 1e-9 ||
          oy0 < ymin - 1e-9 ||
          oy0 > ymax + 1e-9 ||
          ox1 < xmin - 1e-9 ||
          ox1 > xmax + 1e-9 ||
          oy1 < ymin - 1e-9 ||
          oy1 > ymax + 1e-9
        ) {
          return 0xDEAD0002;
        }
        acc = fnv1a64(acc, <u64>st);
        acc = fnv1a64(acc, quant(ox0));
        acc = fnv1a64(acc, quant(oy0));
        acc = fnv1a64(acc, quant(ox1));
        acc = fnv1a64(acc, quant(oy1));
      }
    }
  }

  return acc;
}
