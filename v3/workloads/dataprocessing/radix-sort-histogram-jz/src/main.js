// 4-pass LSD 8-bit radix sort over 4096 key-value pairs with stability & quantile checks.
const N = 4096;
const RADIX = 256;

const keysA = new Uint32Array(N);
const valsA = new Uint32Array(N);
const keysB = new Uint32Array(N);
const valsB = new Uint32Array(N);
const counts = new Uint32Array(RADIX);

function generateData() {
  let s = 0xdeadbeef >>> 0;
  for (let i = 0; i < N; i++) {
    // Xorshift32 mixed with clustered upper bits to exercise tie-breaking stability
    s ^= (s << 13) >>> 0;
    s ^= s >>> 17;
    s ^= (s << 5) >>> 0;
    keysA[i] = (i & 3) === 0 ? (s & 0xffff0000) >>> 0 : s >>> 0;
    valsA[i] = i >>> 0;
  }
}

function radixPass(srcK, srcV, dstK, dstV, shift) {
  for (let b = 0; b < RADIX; b++) counts[b] = 0;
  for (let i = 0; i < N; i++) {
    counts[(srcK[i] >>> shift) & 255]++;
  }
  let sum = 0;
  for (let b = 0; b < RADIX; b++) {
    const c = counts[b];
    counts[b] = sum;
    sum += c;
  }
  for (let i = 0; i < N; i++) {
    const k = srcK[i];
    const bucket = (k >>> shift) & 255;
    const pos = counts[bucket];
    counts[bucket] = pos + 1;
    dstK[pos] = k;
    dstV[pos] = srcV[i];
  }
}

function __workloadChecksum() {
  generateData();

  // 4 LSD passes: A -> B -> A -> B -> A
  radixPass(keysA, valsA, keysB, valsB, 0);
  radixPass(keysB, valsB, keysA, valsA, 8);
  radixPass(keysA, valsA, keysB, valsB, 16);
  radixPass(keysB, valsB, keysA, valsA, 24);

  // Verify non-decreasing order and stability (equal keys preserve original index order)
  let orderErrors = 0;
  let stabilityErrors = 0;
  let uniqueKeys = 1;
  for (let i = 1; i < N; i++) {
    const prevK = keysA[i - 1];
    const curK = keysA[i];
    if (curK < prevK) {
      orderErrors++;
    } else if (curK === prevK) {
      if (valsA[i] <= valsA[i - 1]) stabilityErrors++;
    } else {
      uniqueKeys++;
    }
  }

  // Hash sampled quantiles and aggregate statistics
  let hash = 2166136261 >>> 0;
  for (let i = 0; i < N; i += 32) {
    const k = keysA[i];
    const v = valsA[i];
    hash = Math.imul(hash ^ (k & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((k >>> 16) & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ v, 16777619) >>> 0;
  }
  hash = Math.imul(hash ^ uniqueKeys, 16777619) >>> 0;
  hash = Math.imul(hash ^ orderErrors, 16777619) >>> 0;
  hash = Math.imul(hash ^ stabilityErrors, 16777619) >>> 0;
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
