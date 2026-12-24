// LZ77 sliding-window compressor with 3-byte hash chains + lossless round-trip decoder.
const INPUT_LEN = 4096;
const HASH_BITS = 11;
const HASH_SIZE = 1 << HASH_BITS;
const HASH_MASK = HASH_SIZE - 1;
const WIN_SIZE = 1024;
const MAX_CHAIN = 16;
const MAX_MATCH = 64;

const src = new Uint8Array(INPUT_LEN);
const dst = new Uint8Array(INPUT_LEN);
const tokType = new Uint8Array(INPUT_LEN);
const tokDist = new Uint32Array(INPUT_LEN);
const tokLen = new Uint8Array(INPUT_LEN);
const head = new Int32Array(HASH_SIZE);
const prev = new Int32Array(INPUT_LEN);

function generateCorpus() {
  // Structured log-like byte stream with repeated phrases and varying numeric payloads
  let rng = 0x2468ace1 >>> 0;
  let pos = 0;
  while (pos < INPUT_LEN) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const mode = (rng >>> 28) & 7;
    if (mode < 4 && pos >= 32) {
      // Copy a previous snippet to create realistic LZ77 backreferences
      const dist = 16 + ((rng >>> 16) & 255);
      const start = pos - dist < 0 ? 0 : pos - dist;
      const len = 6 + ((rng >>> 8) & 23);
      for (let k = 0; k < len && pos < INPUT_LEN; k++) {
        src[pos] = src[start + k];
        pos++;
      }
    } else {
      const len = 4 + ((rng >>> 20) & 15);
      for (let k = 0; k < len && pos < INPUT_LEN; k++) {
        rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
        src[pos] = 32 + ((rng >>> 24) % 95);
        pos++;
      }
    }
  }
}

function hash3(i) {
  return (((src[i] << 10) ^ (src[i + 1] << 5) ^ src[i + 2]) * 2654435761 >>> 21) & HASH_MASK;
}

function __workloadChecksum() {
  generateCorpus();
  for (let i = 0; i < HASH_SIZE; i++) head[i] = -1;
  for (let i = 0; i < INPUT_LEN; i++) prev[i] = -1;

  let nTokens = 0;
  let totalMatched = 0;
  let pos = 0;

  while (pos < INPUT_LEN) {
    let bestLen = 0;
    let bestDist = 0;
    if (pos + 2 < INPUT_LEN) {
      const h = hash3(pos);
      let cand = head[h];
      prev[pos] = cand;
      head[h] = pos;

      let steps = 0;
      const minPos = pos - WIN_SIZE;
      while (cand >= 0 && cand >= minPos && steps < MAX_CHAIN) {
        if (src[cand] === src[pos] && src[cand + 1] === src[pos + 1] && src[cand + 2] === src[pos + 2]) {
          let mlen = 3;
          const limit = INPUT_LEN - pos < MAX_MATCH ? INPUT_LEN - pos : MAX_MATCH;
          while (mlen < limit && src[cand + mlen] === src[pos + mlen]) {
            mlen++;
          }
          if (mlen > bestLen) {
            bestLen = mlen;
            bestDist = pos - cand;
            if (bestLen === limit) break;
          }
        }
        cand = prev[cand];
        steps++;
      }
    }

    if (bestLen >= 3) {
      tokType[nTokens] = 1;
      tokDist[nTokens] = bestDist >>> 0;
      tokLen[nTokens] = bestLen & 255;
      nTokens++;
      totalMatched += bestLen;
      // Insert skipped positions into hash chain
      for (let k = 1; k < bestLen; k++) {
        const p = pos + k;
        if (p + 2 < INPUT_LEN) {
          const hk = hash3(p);
          prev[p] = head[hk];
          head[hk] = p;
        }
      }
      pos += bestLen;
    } else {
      tokType[nTokens] = 0;
      tokDist[nTokens] = src[pos];
      tokLen[nTokens] = 1;
      nTokens++;
      pos++;
    }
  }

  // Decompress and verify lossless round-trip
  let outPos = 0;
  for (let t = 0; t < nTokens; t++) {
    if (tokType[t] === 0) {
      dst[outPos++] = tokDist[t] & 255;
    } else {
      const dist = tokDist[t] | 0;
      const len = tokLen[t] | 0;
      for (let k = 0; k < len; k++) {
        dst[outPos] = dst[outPos - dist];
        outPos++;
      }
    }
  }

  let mismatches = 0;
  let hash = 2166136261 >>> 0;
  for (let i = 0; i < INPUT_LEN; i++) {
    if (dst[i] !== src[i]) mismatches++;
    hash = Math.imul(hash ^ dst[i], 16777619) >>> 0;
  }
  hash = Math.imul(hash ^ nTokens, 16777619) >>> 0;
  hash = Math.imul(hash ^ totalMatched, 16777619) >>> 0;
  hash = Math.imul(hash ^ mismatches, 16777619) >>> 0;
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
