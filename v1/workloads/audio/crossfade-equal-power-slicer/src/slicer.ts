export const MAX_SLICES: i32 = 64;

// Flat SOA static storage for transient slice markers (zero heap allocation)
const SLICE_START_PTR = memory.data(MAX_SLICES * 4);
const SLICE_END_PTR = memory.data(MAX_SLICES * 4);
const SLICE_PEAK_PTR = memory.data(MAX_SLICES * 4);

@inline
export function getSliceStart(idx: i32): i32 {
  return load<i32>(SLICE_START_PTR + (<usize>idx << 2));
}

@inline
export function getSliceEnd(idx: i32): i32 {
  return load<i32>(SLICE_END_PTR + (<usize>idx << 2));
}

@inline
export function getSlicePeak(idx: i32): f32 {
  return load<f32>(SLICE_PEAK_PTR + (<usize>idx << 2));
}

function snapToZeroCrossing(bufPtr: usize, len: i32, pos: i32, searchRadius: i32): i32 {
  let lo: i32 = pos - searchRadius;
  let hi: i32 = pos + searchRadius;
  if (lo < 1) lo = 1;
  if (hi >= len) hi = len - 1;

  let bestPos: i32 = pos;
  let bestDist: i32 = searchRadius + 1;

  for (let i: i32 = lo; i <= hi; i++) {
    const prev: f32 = load<f32>(bufPtr + (<usize>(i - 1) << 2));
    const curr: f32 = load<f32>(bufPtr + (<usize>i << 2));
    if (prev <= 0.0 && curr > 0.0) {
      const dist: i32 = i >= pos ? i - pos : pos - i;
      if (dist < bestDist) {
        bestDist = dist;
        bestPos = i;
      }
    }
  }
  return bestPos;
}

export function detectTransientSlices(
  bufPtr: usize,
  len: i32,
  threshold: f32,
  minGap: i32
): i32 {
  let fastEnv: f32 = 0.0;
  let slowEnv: f32 = 0.0;
  let count: i32 = 0;
  let lastOnset: i32 = -minGap;

  // Always start slice 0 at sample 0
  store<i32>(SLICE_START_PTR, 0);
  store<f32>(SLICE_PEAK_PTR, 0.0);
  count = 1;
  lastOnset = 0;

  let curPeak: f32 = 0.0;

  for (let i: i32 = 0; i < len; i++) {
    const s: f32 = Mathf.abs(load<f32>(bufPtr + (<usize>i << 2)));
    if (s > curPeak) curPeak = s;

    fastEnv = 0.85 * fastEnv + 0.15 * s;
    slowEnv = 0.992 * slowEnv + 0.008 * s;

    const flux: f32 = fastEnv - 1.35 * slowEnv;
    if (flux > threshold && (i - lastOnset) >= minGap && i > 32 && (len - i) > 64) {
      if (count < MAX_SLICES) {
        const snapped: i32 = snapToZeroCrossing(bufPtr, len, i, 24);
        if (snapped > getSliceStart(count - 1) + 32) {
          store<i32>(SLICE_END_PTR + (<usize>(count - 1) << 2), snapped);
          store<f32>(SLICE_PEAK_PTR + (<usize>(count - 1) << 2), curPeak);

          store<i32>(SLICE_START_PTR + (<usize>count << 2), snapped);
          store<f32>(SLICE_PEAK_PTR + (<usize>count << 2), s);
          count++;
          lastOnset = snapped;
          curPeak = s;
        }
      }
    }
  }

  store<i32>(SLICE_END_PTR + (<usize>(count - 1) << 2), len);
  store<f32>(SLICE_PEAK_PTR + (<usize>(count - 1) << 2), curPeak);
  return count;
}
