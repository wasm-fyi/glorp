import "./abort";
import {
  MAX_N,
  solveAntitonicMargin,
  solveBoundedSlope,
  solveIsotonicMargin,
} from "./slope_trick";
import {
  oracleDenseDP,
  simdEvalL1Cost,
  simdHashArray,
  verifyConstraints,
} from "./verify_dp";

const Y_BUF: usize = memory.data(MAX_N * 4);
const W_BUF: usize = memory.data(MAX_N * 4);
const OUT_BUF: usize = memory.data(MAX_N * 4);

@inline
function fnv64(h: u64, v: u64): u64 {
  let x = h ^ v;
  x *= 1099511628211;
  return x;
}

function synthesizeSignal(seedIn: u64, n: i32, maxAmp: i32, mode: i32): void {
  let s = seedIn;
  for (let i: i32 = 0; i < n; i++) {
    s = s * 6364136223846793005 + 1442695040888963407;
    const r = <i32>((s >> 33) & 0x7fffffff);
    let base: i32 = 0;
    if (mode == 0) {
      // Staircase + heavy-tailed spike outliers (L1 isotonic test)
      base = (i * maxAmp) / n + ((r % 31) - 15);
      if ((i % 19) == 7) base += ((r % 3) == 0 ? 1 : -1) * (maxAmp / 2);
    } else if (mode == 1) {
      // Decreasing step + noise (antitonic test)
      base = maxAmp - (i * maxAmp) / n + ((r % 25) - 12);
      if ((i % 23) == 5) base += (maxAmp / 3);
    } else {
      // Triangle/sawtooth with impulse noise (bounded-slope TV denoising)
      const p = i % 128;
      base = (p < 64 ? p * 4 : (128 - p) * 4) + ((r % 21) - 10);
      if ((i % 37) == 11) base += 120;
    }
    if (base < 0) base = 0;
    if (base > maxAmp) base = maxAmp;
    store<i32>(Y_BUF + (<usize>i << 2), base);
    store<i32>(W_BUF + (<usize>i << 2), 1 + (r % 3));
  }
}

export function benchmark(): u64 {
  let checksum: u64 = 14695981039346656037;

  // 1. Exact cross-validation against O(n * V) DP oracle on small instances (n=48, V<=140)
  {
    const n: i32 = 48;
    synthesizeSignal(0x123456789abcdef1, n, 120, 0);
    const costIso = solveIsotonicMargin(Y_BUF, W_BUF, OUT_BUF, n, 0);
    const evalIso = simdEvalL1Cost(OUT_BUF, Y_BUF, W_BUF, n);
    const oracleIso = oracleDenseDP(Y_BUF, W_BUF, n, 140, 0, 0, 140);
    if (costIso != evalIso || costIso != oracleIso || !verifyConstraints(OUT_BUF, n, 0, 1000000)) {
      return 0xDEAD0001;
    }
    checksum = fnv64(checksum, <u64>costIso);
    checksum = simdHashArray(OUT_BUF, n, checksum);

    // Margin isotonic: x[i] - x[i-1] >= 1
    const costMargin = solveIsotonicMargin(Y_BUF, W_BUF, OUT_BUF, n, 1);
    const evalMargin = simdEvalL1Cost(OUT_BUF, Y_BUF, W_BUF, n);
    const oracleMargin = oracleDenseDP(Y_BUF, W_BUF, n, 140, 0, 1, 140);
    if (costMargin != evalMargin || costMargin != oracleMargin || !verifyConstraints(OUT_BUF, n, 1, 1000000)) {
      return 0xDEAD0002;
    }
    checksum = fnv64(checksum, <u64>costMargin);
    checksum = simdHashArray(OUT_BUF, n, checksum);

    // Bounded slope: -3 <= x[i] - x[i-1] <= 4
    synthesizeSignal(0xfedcba9876543211, n, 120, 2);
    const costTv = solveBoundedSlope(Y_BUF, W_BUF, OUT_BUF, n, -3, 4);
    const evalTv = simdEvalL1Cost(OUT_BUF, Y_BUF, W_BUF, n);
    const oracleTv = oracleDenseDP(Y_BUF, W_BUF, n, 140, 1, -3, 4);
    if (costTv != evalTv || costTv != oracleTv || !verifyConstraints(OUT_BUF, n, -3, 4)) {
      return 0xDEAD0003;
    }
    checksum = fnv64(checksum, <u64>costTv);
    checksum = simdHashArray(OUT_BUF, n, checksum);
  }

  // 2. Large O(n log n) Isotonic, Antitonic, and Bounded-Slope runs (N = 2048 & 4096)
  const sizes: StaticArray<i32> = [2048, 4096];
  for (let sIdx: i32 = 0; sIdx < 2; sIdx++) {
    const n = sizes[sIdx];

    synthesizeSignal(0x9e3779b97f4a7c15 + <u64>sIdx * 101, n, 10000, 0);
    const cIso = solveIsotonicMargin(Y_BUF, W_BUF, OUT_BUF, n, 0);
    if (cIso != simdEvalL1Cost(OUT_BUF, Y_BUF, W_BUF, n) || !verifyConstraints(OUT_BUF, n, 0, 10000000)) {
      return 0xDEAD0004;
    }
    checksum = fnv64(checksum, <u64>cIso);
    checksum = simdHashArray(OUT_BUF, n, checksum);

    synthesizeSignal(0x55aa3311cafe0001 + <u64>sIdx * 211, n, 10000, 1);
    const cAnti = solveAntitonicMargin(Y_BUF, W_BUF, OUT_BUF, n, 1);
    if (cAnti != simdEvalL1Cost(OUT_BUF, Y_BUF, W_BUF, n) || !verifyConstraints(OUT_BUF, n, -10000000, -1)) {
      return 0xDEAD0005;
    }
    checksum = fnv64(checksum, <u64>cAnti);
    checksum = simdHashArray(OUT_BUF, n, checksum);

    synthesizeSignal(0xdeadbeef12345678 + <u64>sIdx * 307, n, 1000, 2);
    const cSlope = solveBoundedSlope(Y_BUF, W_BUF, OUT_BUF, n, -6, 6);
    if (cSlope != simdEvalL1Cost(OUT_BUF, Y_BUF, W_BUF, n) || !verifyConstraints(OUT_BUF, n, -6, 6)) {
      return 0xDEAD0006;
    }
    checksum = fnv64(checksum, <u64>cSlope);
    checksum = simdHashArray(OUT_BUF, n, checksum);
  }

  return checksum;
}
