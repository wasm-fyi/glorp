import {
  MAX_OUT_PTS,
  MAX_SUBPATHS,
  dist2D,
  inX,
  inY,
  outX,
  outY,
  subCount,
  subStart,
} from "./path";

export const MAX_DASHES: i32 = 32;
export const dashBuf = new StaticArray<f64>(MAX_DASHES);
const normDashes = new StaticArray<f64>(MAX_DASHES * 2);

export class DashResult {
  numSubpaths: i32 = 0;
  numPoints: i32 = 0;
  cycleCount: i32 = 0;
  period: f64 = 0.0;
}

export const gResult = new DashResult();

export function walkDashPattern(
  nPts: i32,
  closed: bool,
  rawDashCount: i32,
  phaseOffset: f64
): bool {
  gResult.numSubpaths = 0;
  gResult.numPoints = 0;
  gResult.cycleCount = 0;
  gResult.period = 0.0;

  if (nPts < 2 || rawDashCount <= 0 || rawDashCount > MAX_DASHES) {
    return false;
  }

  // Per SVG stroke-dasharray spec: duplicate odd-length arrays
  let normLen: i32 = rawDashCount;
  for (let i: i32 = 0; i < rawDashCount; i++) {
    const v = unchecked(dashBuf[i]);
    if (v < 0.0) return false;
    unchecked((normDashes[i] = v));
  }
  if ((rawDashCount & 1) == 1) {
    for (let i: i32 = 0; i < rawDashCount; i++) {
      unchecked((normDashes[rawDashCount + i] = normDashes[i]));
    }
    normLen = rawDashCount * 2;
  }

  let period: f64 = 0.0;
  for (let i: i32 = 0; i < normLen; i++) {
    period += unchecked(normDashes[i]);
  }
  if (period <= 1e-12) {
    // Degenerate zero-sum dash array: emit solid path
    return false;
  }
  gResult.period = period;

  // Normalize phase offset modulo period into [0, period)
  let offset = phaseOffset % period;
  if (offset < 0.0) offset += period;

  // Fast-forward dash cursor to initial phase offset
  let dashIdx: i32 = 0;
  let dashRem: f64 = unchecked(normDashes[0]);
  while (offset >= dashRem - 1e-12) {
    offset -= dashRem;
    if (offset < 0.0) offset = 0.0;
    dashIdx++;
    if (dashIdx >= normLen) dashIdx = 0;
    dashRem = unchecked(normDashes[dashIdx]);
    if (offset < 1e-12) break;
  }
  dashRem -= offset;
  if (dashRem < 0.0) dashRem = 0.0;

  let isOn: bool = (dashIdx & 1) == 0;
  let activeSubIdx: i32 = -1;
  let outPtCount: i32 = 0;
  let subPathCount: i32 = 0;
  let cycles: i32 = 0;

  const segTotal: i32 = closed ? nPts : nPts - 1;
  const EPS: f64 = 1e-11;

  for (let s: i32 = 0; s < segTotal; s++) {
    const i0 = s;
    const i1 = s + 1 < nPts ? s + 1 : 0;
    const x0 = unchecked(inX[i0]);
    const y0 = unchecked(inY[i0]);
    const x1 = unchecked(inX[i1]);
    const y1 = unchecked(inY[i1]);

    const segLen = dist2D(x0, y0, x1, y1);
    if (segLen <= EPS) continue;

    let pos: f64 = 0.0;

    while (pos < segLen - EPS) {
      // Skip zero-length intervals (or emit zero-length dot if isOn)
      if (dashRem <= EPS) {
        if (isOn && activeSubIdx < 0 && subPathCount < MAX_SUBPATHS && outPtCount < MAX_OUT_PTS) {
          const tDot = pos / segLen;
          const px = x0 + (x1 - x0) * tDot;
          const py = y0 + (y1 - y0) * tDot;
          unchecked((subStart[subPathCount] = outPtCount));
          unchecked((subCount[subPathCount] = 1));
          unchecked((outX[outPtCount] = px));
          unchecked((outY[outPtCount] = py));
          outPtCount++;
          subPathCount++;
        }
        dashIdx++;
        if (dashIdx >= normLen) {
          dashIdx = 0;
          cycles++;
        }
        dashRem = unchecked(normDashes[dashIdx]);
        isOn = (dashIdx & 1) == 0;
        activeSubIdx = -1;
        continue;
      }

      const remSeg = segLen - pos;
      const step = remSeg < dashRem ? remSeg : dashRem;
      const nextPos = pos + step;

      if (isOn) {
        const tA = pos / segLen;
        const tB = nextPos / segLen;
        const ax = x0 + (x1 - x0) * tA;
        const ay = y0 + (y1 - y0) * tA;
        const bx = x0 + (x1 - x0) * tB;
        const by = y0 + (y1 - y0) * tB;

        if (activeSubIdx < 0) {
          if (subPathCount < MAX_SUBPATHS && outPtCount + 1 < MAX_OUT_PTS) {
            activeSubIdx = subPathCount;
            unchecked((subStart[activeSubIdx] = outPtCount));
            unchecked((subCount[activeSubIdx] = 2));
            unchecked((outX[outPtCount] = ax));
            unchecked((outY[outPtCount] = ay));
            unchecked((outX[outPtCount + 1] = bx));
            unchecked((outY[outPtCount + 1] = by));
            outPtCount += 2;
            subPathCount++;
          }
        } else {
          if (outPtCount < MAX_OUT_PTS) {
            unchecked((outX[outPtCount] = bx));
            unchecked((outY[outPtCount] = by));
            outPtCount++;
            unchecked((subCount[activeSubIdx] = subCount[activeSubIdx] + 1));
          }
        }
      }

      pos = nextPos;
      dashRem -= step;

      if (dashRem <= EPS) {
        dashIdx++;
        if (dashIdx >= normLen) {
          dashIdx = 0;
          cycles++;
        }
        dashRem = unchecked(normDashes[dashIdx]);
        isOn = (dashIdx & 1) == 0;
        activeSubIdx = -1;
      }
    }
  }

  gResult.numSubpaths = subPathCount;
  gResult.numPoints = outPtCount;
  gResult.cycleCount = cycles;
  return true;
}
