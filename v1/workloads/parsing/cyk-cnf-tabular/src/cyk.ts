import {
  MAX_NTS,
  getBinCount,
  getBinLhs,
  getBinRhs1,
  getBinRhs2,
  getNumNts,
  getPairMask,
  getStartNt,
  getTermMask,
} from "./grammar";

export const MAX_N: i32 = 48;
// Upper-triangular chart flattened as [len_idx * MAX_N + i] where len_idx = len - 1
const CHART_CELLS: i32 = MAX_N * MAX_N;

// u32 bitmask per (len-1, i)
const chartMaskPtr: usize = memory.data(CHART_CELLS * 4);
// Backpointers per (cell, nt): splitK (u8), leftNt (u8), rightNt (u8), valid (u8) => 4 bytes
const bpPtr: usize = memory.data(CHART_CELLS * MAX_NTS * 4);
// Tree count DP (u64) per (cell, nt)
const countPtr: usize = memory.data(CHART_CELLS * MAX_NTS * 8);
// Input buffer
export const inputPtr: usize = memory.data(MAX_N);
// Reconstructed leaf stream for tree verification
const reconPtr: usize = memory.data(MAX_N);
let reconLen: i32 = 0;

@inline function cellIdx(i: i32, len: i32): i32 {
  return (len - 1) * MAX_N + i;
}

export function cykRun(n: i32): bool {
  if (n <= 0 || n > MAX_N) return false;
  const numNts = getNumNts();
  const binCnt = getBinCount();

  // Clear chart cells used for [0..n]
  for (let len: i32 = 1; len <= n; len++) {
    const maxI: i32 = n - len;
    for (let i: i32 = 0; i <= maxI; i++) {
      const c = cellIdx(i, len);
      store<u32>(chartMaskPtr + <usize>(c << 2), 0);
      const baseBp = bpPtr + <usize>((c * MAX_NTS) << 2);
      const baseCnt = countPtr + <usize>((c * MAX_NTS) << 3);
      for (let nt: i32 = 0; nt < numNts; nt++) {
        store<u32>(baseBp + <usize>(nt << 2), 0);
        store<u64>(baseCnt + <usize>(nt << 3), 0);
      }
    }
  }

  // Base row: length = 1
  for (let i: i32 = 0; i < n; i++) {
    const term = <i32>load<u8>(inputPtr + <usize>i);
    const mask = getTermMask(term);
    const c = cellIdx(i, 1);
    store<u32>(chartMaskPtr + <usize>(c << 2), mask);
    const baseBp = bpPtr + <usize>((c * MAX_NTS) << 2);
    const baseCnt = countPtr + <usize>((c * MAX_NTS) << 3);
    for (let nt: i32 = 0; nt < numNts; nt++) {
      if ((mask & (<u32>1 << <u32>nt)) != 0) {
        // valid=1, terminal marker split=0xFF
        store<u32>(baseBp + <usize>(nt << 2), 0x010000FF);
        store<u64>(baseCnt + <usize>(nt << 3), 1);
      }
    }
  }

  // Bottom-up spans len = 2 .. n
  for (let len: i32 = 2; len <= n; len++) {
    const maxI: i32 = n - len;
    for (let i: i32 = 0; i <= maxI; i++) {
      const c = cellIdx(i, len);
      let accMask: u32 = 0;

      for (let split: i32 = 1; split < len; split++) {
        const leftCell = cellIdx(i, split);
        const rightCell = cellIdx(i + split, len - split);
        const leftMask = load<u32>(chartMaskPtr + <usize>(leftCell << 2));
        if (leftMask == 0) continue;
        const rightMask = load<u32>(chartMaskPtr + <usize>(rightCell << 2));
        if (rightMask == 0) continue;

        // Iterate rules or bitmask pairs
        for (let r: i32 = 0; r < binCnt; r++) {
          const b = getBinRhs1(r);
          if ((leftMask & (<u32>1 << <u32>b)) == 0) continue;
          const cc = getBinRhs2(r);
          if ((rightMask & (<u32>1 << <u32>cc)) == 0) continue;
          const a = getBinLhs(r);

          const aBit = <u32>1 << <u32>a;
          if ((accMask & aBit) == 0) {
            accMask |= aBit;
            // Record first witness backpointer: (valid=1 << 24) | (cc << 16) | (b << 8) | split
            const packed: u32 = (<u32>1 << 24) | (<u32>cc << 16) | (<u32>b << 8) | <u32>split;
            store<u32>(bpPtr + <usize>(((c * MAX_NTS + a) << 2)), packed);
          }

          const lc = load<u64>(countPtr + <usize>(((leftCell * MAX_NTS + b) << 3)));
          const rc = load<u64>(countPtr + <usize>(((rightCell * MAX_NTS + cc) << 3)));
          const dstCntPtr = countPtr + <usize>(((c * MAX_NTS + a) << 3));
          store<u64>(dstCntPtr, load<u64>(dstCntPtr) + lc * rc);
        }
      }

      store<u32>(chartMaskPtr + <usize>(c << 2), accMask);
    }
  }

  const rootCell = cellIdx(0, n);
  const rootMask = load<u32>(chartMaskPtr + <usize>(rootCell << 2));
  return (rootMask & (<u32>1 << <u32>getStartNt())) != 0;
}

export function cykTreeCount(n: i32): u64 {
  const rootCell = cellIdx(0, n);
  return load<u64>(countPtr + <usize>(((rootCell * MAX_NTS + getStartNt()) << 3)));
}

export function cykChartMask(i: i32, len: i32): u32 {
  return load<u32>(chartMaskPtr + <usize>(cellIdx(i, len) << 2));
}

function reconstructNode(i: i32, len: i32, nt: i32, hashIn: u64): u64 {
  const c = cellIdx(i, len);
  const packed = load<u32>(bpPtr + <usize>(((c * MAX_NTS + nt) << 2)));
  const valid = (packed >> 24) & 0xFF;
  if (valid == 0) return 0;

  let h = hashIn ^ ((<u64>nt << 32) | (<u64>i << 16) | <u64>len);
  h *= 1099511628211;

  if (len == 1) {
    const term = load<u8>(inputPtr + <usize>i);
    if (reconLen < MAX_N) {
      store<u8>(reconPtr + <usize>reconLen, term);
      reconLen += 1;
    }
    return h ^ <u64>term;
  }

  const split = <i32>(packed & 0xFF);
  const leftNt = <i32>((packed >> 8) & 0xFF);
  const rightNt = <i32>((packed >> 16) & 0xFF);
  // Verify pair is actually a valid binary rule in the loaded grammar
  if ((getPairMask(leftNt, rightNt) & (<u32>1 << <u32>nt)) == 0) {
    return 0;
  }

  h = reconstructNode(i, split, leftNt, h);
  if (h == 0) return 0;
  h = reconstructNode(i + split, len - split, rightNt, h);
  return h;
}

export function verifyReconstructedTree(n: i32): u64 {
  reconLen = 0;
  const h = reconstructNode(0, n, getStartNt(), 14695981039346656037);
  if (h == 0 || reconLen != n) return 0;
  for (let i: i32 = 0; i < n; i++) {
    if (load<u8>(reconPtr + <usize>i) != load<u8>(inputPtr + <usize>i)) {
      return 0;
    }
  }
  return h;
}
