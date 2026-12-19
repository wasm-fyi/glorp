export const MAX_IN_PTS: i32 = 256;
export const MAX_OUT_PTS: i32 = 4096;
export const MAX_SUBPATHS: i32 = 2048;

export const inX = new StaticArray<f64>(MAX_IN_PTS);
export const inY = new StaticArray<f64>(MAX_IN_PTS);

export const outX = new StaticArray<f64>(MAX_OUT_PTS);
export const outY = new StaticArray<f64>(MAX_OUT_PTS);
export const subStart = new StaticArray<i32>(MAX_SUBPATHS);
export const subCount = new StaticArray<i32>(MAX_SUBPATHS);

@inline
export function dist2D(x0: f64, y0: f64, x1: f64, y1: f64): f64 {
  const dx = x1 - x0;
  const dy = y1 - y0;
  return Math.sqrt(dx * dx + dy * dy);
}

export function polylineLength(n: i32, closed: bool): f64 {
  if (n < 2) return 0.0;
  let total: f64 = 0.0;
  for (let i: i32 = 1; i < n; i++) {
    total += dist2D(
      unchecked(inX[i - 1]),
      unchecked(inY[i - 1]),
      unchecked(inX[i]),
      unchecked(inY[i])
    );
  }
  if (closed) {
    total += dist2D(
      unchecked(inX[n - 1]),
      unchecked(inY[n - 1]),
      unchecked(inX[0]),
      unchecked(inY[0])
    );
  }
  return total;
}

export function outputTotalOnLength(numSubs: i32): f64 {
  let sum: f64 = 0.0;
  for (let s: i32 = 0; s < numSubs; s++) {
    const start = unchecked(subStart[s]);
    const cnt = unchecked(subCount[s]);
    for (let i: i32 = 1; i < cnt; i++) {
      const idx = start + i;
      sum += dist2D(
        unchecked(outX[idx - 1]),
        unchecked(outY[idx - 1]),
        unchecked(outX[idx]),
        unchecked(outY[idx])
      );
    }
  }
  return sum;
}
