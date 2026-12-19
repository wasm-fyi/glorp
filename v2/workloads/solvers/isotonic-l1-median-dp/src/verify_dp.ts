// Independent O(n * V) discretized DP oracle + SIMD128 verification/hashing.

const DP_VAL_CAP: i32 = 160;
const DP_PREV: usize = memory.data(DP_VAL_CAP * 8);
const DP_CURR: usize = memory.data(DP_VAL_CAP * 8);

@inline
function i64Abs(x: i64): i64 {
  return x < 0 ? -x : x;
}

// Exact O(n * V) DP for L1 constrained fit over discrete integer states [0..maxV].
// Mode 0: isotonic x[i] - x[i-1] >= dMin
// Mode 1: bounded slope dMin <= x[i] - x[i-1] <= dMax
export function oracleDenseDP(
  yPtr: usize,
  wPtr: usize,
  n: i32,
  maxV: i32,
  mode: i32,
  dMin: i32,
  dMax: i32
): i64 {
  const INF: i64 = 10000000000000;
  for (let v: i32 = 0; v <= maxV; v++) {
    const y0 = <i64>load<i32>(yPtr);
    const w0 = <i64>load<i32>(wPtr);
    store<i64>(DP_PREV + (<usize>v << 3), w0 * i64Abs(<i64>v - y0));
  }

  for (let i: i32 = 1; i < n; i++) {
    const yi = <i64>load<i32>(yPtr + (<usize>i << 2));
    const wi = <i64>load<i32>(wPtr + (<usize>i << 2));
    for (let v: i32 = 0; v <= maxV; v++) {
      let best = INF;
      if (mode == 0) {
        const prevMax = v - dMin;
        for (let pv: i32 = 0; pv <= prevMax; pv++) {
          const c = load<i64>(DP_PREV + (<usize>pv << 3));
          if (c < best) best = c;
        }
      } else {
        let pLo = v - dMax;
        let pHi = v - dMin;
        if (pLo < 0) pLo = 0;
        if (pHi > maxV) pHi = maxV;
        for (let pv: i32 = pLo; pv <= pHi; pv++) {
          const c = load<i64>(DP_PREV + (<usize>pv << 3));
          if (c < best) best = c;
        }
      }
      store<i64>(DP_CURR + (<usize>v << 3), best + wi * i64Abs(<i64>v - yi));
    }
    memory.copy(DP_PREV, DP_CURR, <usize>(maxV + 1) << 3);
  }

  let ans = INF;
  for (let v: i32 = 0; v <= maxV; v++) {
    const c = load<i64>(DP_PREV + (<usize>v << 3));
    if (c < ans) ans = c;
  }
  return ans;
}

// SIMD128 vectorized L1 weighted objective computation: sum_i w[i] * |x[i] - y[i]|
export function simdEvalL1Cost(xPtr: usize, yPtr: usize, wPtr: usize, n: i32): i64 {
  let acc = i64x2.splat(0);
  let i: i32 = 0;
  for (; i + 4 <= n; i += 4) {
    const off = <usize>i << 2;
    const vx = v128.load(xPtr + off);
    const vy = v128.load(yPtr + off);
    const vw = v128.load(wPtr + off);
    const diff = i32x4.abs(i32x4.sub(vx, vy));
    const term = i32x4.mul(diff, vw);
    // Widen 4x i32 -> 2x i64 pairs via extmul/add
    const lo = i64x2.extend_low_i32x4_s(term);
    const hi = i64x2.extend_high_i32x4_s(term);
    acc = i64x2.add(acc, i64x2.add(lo, hi));
  }
  let total = i64x2.extract_lane(acc, 0) + i64x2.extract_lane(acc, 1);
  for (; i < n; i++) {
    const off = <usize>i << 2;
    const xi = <i64>load<i32>(xPtr + off);
    const yi = <i64>load<i32>(yPtr + off);
    const wi = <i64>load<i32>(wPtr + off);
    total += wi * i64Abs(xi - yi);
  }
  return total;
}

// Verify difference constraints dMin <= x[i] - x[i-1] <= dMax (pass large dMax for unbounded).
export function verifyConstraints(xPtr: usize, n: i32, dMin: i32, dMax: i32): bool {
  for (let i: i32 = 1; i < n; i++) {
    const prev = load<i32>(xPtr + (<usize>(i - 1) << 2));
    const curr = load<i32>(xPtr + (<usize>i << 2));
    const d = curr - prev;
    if (d < dMin || d > dMax) return false;
  }
  return true;
}

// SIMD128 array hash using saturating float-to-int mixing + FNV-1a
export function simdHashArray(xPtr: usize, n: i32, hInit: u64): u64 {
  let acc = i32x4.splat(<i32>(hInit & 0xffffffff));
  const prime = i32x4.splat(16777619);
  const scale = f32x4.splat(0.125);
  let i: i32 = 0;
  for (; i + 4 <= n; i += 4) {
    const v = v128.load(xPtr + (<usize>i << 2));
    const sat = i32x4.trunc_sat_f32x4_s(f32x4.mul(f32x4.convert_i32x4_s(v), scale));
    acc = i32x4.mul(v128.xor(acc, v128.xor(v, sat)), prime);
  }
  let h = hInit;
  h ^= <u64>(<u32>i32x4.extract_lane(acc, 0)) | ((<u64>(<u32>i32x4.extract_lane(acc, 1))) << 32);
  h *= 1099511628211;
  h ^= <u64>(<u32>i32x4.extract_lane(acc, 2)) | ((<u64>(<u32>i32x4.extract_lane(acc, 3))) << 32);
  h *= 1099511628211;
  for (; i < n; i++) {
    h ^= <u64>(<u32>load<i32>(xPtr + (<usize>i << 2)));
    h *= 1099511628211;
  }
  return h;
}
