import {
  clearLeftHeap,
  clearRightHeap,
  leftPeek,
  leftPop,
  leftPush,
  leftSize,
  resetHeaps,
  rightPeek,
  rightPop,
  rightPush,
  rightSize,
} from "./heaps";

export const MAX_N: i32 = 4096;
const OPT_L_BUF: usize = memory.data(MAX_N * 8);
const OPT_R_BUF: usize = memory.data(MAX_N * 8);

const INF_POS: i64 = 4000000000000;
const INF_NEG: i64 = -4000000000000;

export let minCost: i64 = 0;
let shiftL: i64 = 0;
let shiftR: i64 = 0;

export function slopeReset(): void {
  resetHeaps();
  minCost = 0;
  shiftL = 0;
  shiftR = 0;
}

@inline
function leftTop(): i64 {
  return leftSize > 0 ? leftPeek() + shiftL : INF_NEG;
}

@inline
function rightTop(): i64 {
  return rightSize > 0 ? rightPeek() + shiftR : INF_POS;
}

// Adds |x - a| to the convex piecewise-linear function.
export function addAbs(a: i64): void {
  const l0 = leftTop();
  const r0 = rightTop();
  if (a < l0) {
    minCost += l0 - a;
    leftPush(a - shiftL);
    leftPush(a - shiftL);
    const popped = leftPop() + shiftL;
    rightPush(popped - shiftR);
  } else if (a > r0) {
    minCost += a - r0;
    rightPush(a - shiftR);
    rightPush(a - shiftR);
    const popped = rightPop() + shiftR;
    leftPush(popped - shiftL);
  } else {
    leftPush(a - shiftL);
    rightPush(a - shiftR);
  }
}

// Adds w * |x - a| (w >= 1) to the convex piecewise-linear function.
export function addWeightedAbs(a: i64, w: i32): void {
  for (let k: i32 = 0; k < w; k++) {
    addAbs(a);
  }
}

// Prefix-min infimal convolution: g(x) = min_{t <= x} f(t).
export function prefixMin(): void {
  clearRightHeap();
}

// Suffix-min infimal convolution: g(x) = min_{t >= x} f(t).
export function suffixMin(): void {
  clearLeftHeap();
}

// Sliding window infimal convolution: g(x) = min_{x - dMax <= t <= x - dMin} f(t),
// i.e., x_curr - x_prev in [dMin, dMax].
export function slideWindowMin(dMin: i64, dMax: i64): void {
  shiftL += dMin;
  shiftR += dMax;
}

// Solve L1 Isotonic / Margin-Monotonic Regression:
// minimize sum_i w[i] * |x[i] - y[i]| subject to x[i] - x[i-1] >= margin.
// Returns optimal minimum L1 cost and writes reconstructed x[0..n-1] into outPtr.
export function solveIsotonicMargin(
  yPtr: usize,
  wPtr: usize,
  outPtr: usize,
  n: i32,
  margin: i64
): i64 {
  slopeReset();
  for (let i: i32 = 0; i < n; i++) {
    if (i > 0) {
      prefixMin();
      if (margin != 0) {
        slideWindowMin(margin, margin);
      }
    }
    const yi = <i64>load<i32>(yPtr + (<usize>i << 2));
    const wi = load<i32>(wPtr + (<usize>i << 2));
    addWeightedAbs(yi, wi);

    store<i64>(OPT_L_BUF + (<usize>i << 3), leftTop());
    store<i64>(OPT_R_BUF + (<usize>i << 3), rightTop());
  }

  let cur = load<i64>(OPT_L_BUF + (<usize>(n - 1) << 3));
  if (cur <= INF_NEG) cur = 0;
  store<i32>(outPtr + (<usize>(n - 1) << 2), <i32>cur);

  for (let i: i32 = n - 2; i >= 0; i--) {
    const bound = cur - margin;
    const rOpt = load<i64>(OPT_R_BUF + (<usize>i << 3));
    cur = bound < rOpt ? bound : rOpt;
    store<i32>(outPtr + (<usize>i << 2), <i32>cur);
  }
  return minCost;
}

// Solve L1 Antitonic Regression: x[i] <= x[i-1] - margin.
export function solveAntitonicMargin(
  yPtr: usize,
  wPtr: usize,
  outPtr: usize,
  n: i32,
  margin: i64
): i64 {
  slopeReset();
  for (let i: i32 = 0; i < n; i++) {
    if (i > 0) {
      suffixMin();
      if (margin != 0) {
        slideWindowMin(-margin, -margin);
      }
    }
    const yi = <i64>load<i32>(yPtr + (<usize>i << 2));
    const wi = load<i32>(wPtr + (<usize>i << 2));
    addWeightedAbs(yi, wi);

    store<i64>(OPT_L_BUF + (<usize>i << 3), leftTop());
    store<i64>(OPT_R_BUF + (<usize>i << 3), rightTop());
  }

  let cur = load<i64>(OPT_R_BUF + (<usize>(n - 1) << 3));
  if (cur >= INF_POS) cur = 0;
  store<i32>(outPtr + (<usize>(n - 1) << 2), <i32>cur);

  for (let i: i32 = n - 2; i >= 0; i--) {
    const bound = cur + margin;
    const lOpt = load<i64>(OPT_L_BUF + (<usize>i << 3));
    cur = bound > lOpt ? bound : lOpt;
    store<i32>(outPtr + (<usize>i << 2), <i32>cur);
  }
  return minCost;
}

// Solve L1 Bounded-Slope (Total Variation / Lipschitz) Denoising:
// minimize sum_i w[i] * |x[i] - y[i]| subject to dMin <= x[i] - x[i-1] <= dMax.
export function solveBoundedSlope(
  yPtr: usize,
  wPtr: usize,
  outPtr: usize,
  n: i32,
  dMin: i64,
  dMax: i64
): i64 {
  slopeReset();
  for (let i: i32 = 0; i < n; i++) {
    if (i > 0) {
      slideWindowMin(dMin, dMax);
    }
    const yi = <i64>load<i32>(yPtr + (<usize>i << 2));
    const wi = load<i32>(wPtr + (<usize>i << 2));
    addWeightedAbs(yi, wi);

    store<i64>(OPT_L_BUF + (<usize>i << 3), leftTop());
    store<i64>(OPT_R_BUF + (<usize>i << 3), rightTop());
  }

  let cur = load<i64>(OPT_L_BUF + (<usize>(n - 1) << 3));
  if (cur <= INF_NEG) cur = 0;
  store<i32>(outPtr + (<usize>(n - 1) << 2), <i32>cur);

  for (let i: i32 = n - 2; i >= 0; i--) {
    const lo = cur - dMax;
    const hi = cur - dMin;
    const lOpt = load<i64>(OPT_L_BUF + (<usize>i << 3));
    let next = lOpt;
    if (next < lo) next = lo;
    if (next > hi) next = hi;
    cur = next;
    store<i32>(outPtr + (<usize>i << 2), <i32>cur);
  }
  return minCost;
}
