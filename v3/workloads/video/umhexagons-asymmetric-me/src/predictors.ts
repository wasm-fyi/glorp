import { MB_COLS, MV_FIELD_PTR, NUM_MBS } from "./constants";

@external("umh_mem", "umh_load_coloc_mvx")
declare function umhLoadColocMvx(mbIdx: i32): i32;

@external("umh_mem", "umh_load_coloc_mvy")
declare function umhLoadColocMvy(mbIdx: i32): i32;

export class MvCandidate {
  mvx: i32 = 0;
  mvy: i32 = 0;
}

@inline
export function storeMbMv(mbIdx: i32, mvx: i32, mvy: i32, cost: i32, sad: i32): void {
  const ptr = MV_FIELD_PTR + <usize>(mbIdx << 4);
  store<i32>(ptr, mvx);
  store<i32>(ptr + 4, mvy);
  store<i32>(ptr + 8, cost);
  store<i32>(ptr + 12, sad);
}

@inline
export function loadMbMvx(mbIdx: i32): i32 {
  return load<i32>(MV_FIELD_PTR + <usize>(mbIdx << 4));
}

@inline
export function loadMbMvy(mbIdx: i32): i32 {
  return load<i32>(MV_FIELD_PTR + <usize>(mbIdx << 4) + 4);
}

@inline
function median3(a: i32, b: i32, c: i32): i32 {
  const mn = min(a, b);
  const mx = max(a, b);
  return max(mn, min(mx, c));
}

/**
 * Computes H.264-style spatial median Motion Vector Predictor (PMV)
 * from neighbors A (left), B (top), C (top-right, falling back to top-left D).
 */
export function computeMedianPmv(mbX: i32, mbY: i32, out: MvCandidate): void {
  const hasA = mbX > 0;
  const hasB = mbY > 0;
  const hasC = mbY > 0 && mbX + 1 < MB_COLS;
  const hasD = mbY > 0 && mbX > 0;

  const idxA = mbY * MB_COLS + (mbX - 1);
  const idxB = (mbY - 1) * MB_COLS + mbX;
  const idxC = (mbY - 1) * MB_COLS + (mbX + 1);
  const idxD = (mbY - 1) * MB_COLS + (mbX - 1);

  const ax = hasA ? loadMbMvx(idxA) : 0;
  const ay = hasA ? loadMbMvy(idxA) : 0;
  const bx = hasB ? loadMbMvx(idxB) : 0;
  const by = hasB ? loadMbMvy(idxB) : 0;

  let cx: i32 = 0;
  let cy: i32 = 0;
  if (hasC) {
    cx = loadMbMvx(idxC);
    cy = loadMbMvy(idxC);
  } else if (hasD) {
    cx = loadMbMvx(idxD);
    cy = loadMbMvy(idxD);
  }

  if (hasA && !hasB && !hasC && !hasD) {
    out.mvx = ax;
    out.mvy = ay;
  } else if (!hasA && hasB && !hasC && !hasD) {
    out.mvx = bx;
    out.mvy = by;
  } else {
    out.mvx = median3(ax, bx, cx);
    out.mvy = median3(ay, by, cy);
  }
}

/**
 * Signed Exp-Golomb se(v) bit-length approximation for MV residual (qpel units).
 */
@inline
export function expGolombBits(delta: i32): i32 {
  const absV = delta < 0 ? -delta : delta;
  if (absV == 0) return 1;
  const codeNum = absV * 2;
  const bits = 32 - clz(codeNum + 1);
  return bits * 2 - 1;
}

@inline
export function computeMvRateCost(mvxQpel: i32, mvyQpel: i32, pmvxQpel: i32, pmvyQpel: i32, lambdaQ: i32): i32 {
  const b = expGolombBits(mvxQpel - pmvxQpel) + expGolombBits(mvyQpel - pmvyQpel);
  return (lambdaQ * b) >> 2;
}

export function gatherInitialPredictors(
  mbX: i32,
  mbY: i32,
  hasColoc: bool,
  pmv: MvCandidate,
  candX: StaticArray<i32>,
  candY: StaticArray<i32>
): i32 {
  let count: i32 = 0;
  // 0: Median PMV
  candX[count] = pmv.mvx;
  candY[count] = pmv.mvy;
  count++;

  // 1: Zero MV (0, 0)
  candX[count] = 0;
  candY[count] = 0;
  count++;

  // 2: Left (A)
  if (mbX > 0) {
    const idx = mbY * MB_COLS + (mbX - 1);
    candX[count] = loadMbMvx(idx);
    candY[count] = loadMbMvy(idx);
    count++;
  }
  // 3: Top (B)
  if (mbY > 0) {
    const idx = (mbY - 1) * MB_COLS + mbX;
    candX[count] = loadMbMvx(idx);
    candY[count] = loadMbMvy(idx);
    count++;
  }
  // 4: Top-Right (C) or Top-Left (D)
  if (mbY > 0 && mbX + 1 < MB_COLS) {
    const idx = (mbY - 1) * MB_COLS + (mbX + 1);
    candX[count] = loadMbMvx(idx);
    candY[count] = loadMbMvy(idx);
    count++;
  } else if (mbY > 0 && mbX > 0) {
    const idx = (mbY - 1) * MB_COLS + (mbX - 1);
    candX[count] = loadMbMvx(idx);
    candY[count] = loadMbMvy(idx);
    count++;
  }

  // 5: Co-located temporal predictor from $ref_bank
  if (hasColoc) {
    const mbIdx = mbY * MB_COLS + mbX;
    if (mbIdx < NUM_MBS) {
      candX[count] = umhLoadColocMvx(mbIdx);
      candY[count] = umhLoadColocMvy(mbIdx);
      count++;
    }
  }
  return count;
}
