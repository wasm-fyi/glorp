// Banded Smith-Waterman local DNA sequence alignment with affine gap penalties.
const SEQ_LEN = 256;
const BAND_W = 48;
const N_PAIRS = 16;

const seqA = new Uint8Array(SEQ_LEN);
const seqB = new Uint8Array(SEQ_LEN);
const hPrev = new Int32Array(SEQ_LEN + 1);
const hCurr = new Int32Array(SEQ_LEN + 1);
const eCurr = new Int32Array(SEQ_LEN + 1);
const fPrev = new Int32Array(SEQ_LEN + 1);
const fCurr = new Int32Array(SEQ_LEN + 1);

const SUB_MAT = new Int32Array(16);

function initSubMatrix() {
  // 4x4 nucleotide scoring: A=0, C=1, G=2, T=3 (transitions penalized less than transversions)
  SUB_MAT[0] = 5;  SUB_MAT[1] = -4; SUB_MAT[2] = -2; SUB_MAT[3] = -4;
  SUB_MAT[4] = -4; SUB_MAT[5] = 5;  SUB_MAT[6] = -4; SUB_MAT[7] = -2;
  SUB_MAT[8] = -2; SUB_MAT[9] = -4; SUB_MAT[10] = 5; SUB_MAT[11] = -4;
  SUB_MAT[12] = -4; SUB_MAT[13] = -2; SUB_MAT[14] = -4; SUB_MAT[15] = 5;
}

function alignPair(seed) {
  let rng = seed >>> 0;
  for (let i = 0; i < SEQ_LEN; i++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const base = (rng >>> 30) & 3;
    seqA[i] = base;
    // Generate homologous sequence with mutations, insertions, and deletions
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const r = (rng >>> 24) & 255;
    if (r < 200) {
      seqB[i] = base;
    } else if (r < 240) {
      seqB[i] = (base + 1 + ((rng >>> 16) & 2)) & 3;
    } else {
      seqB[i] = (rng >>> 12) & 3;
    }
  }
  // Introduce a small local shift (indel block) in the middle
  const shiftPos = 40 + ((seed >>> 4) & 63);
  for (let i = SEQ_LEN - 1; i > shiftPos + 3; i--) {
    seqB[i] = seqB[i - 3];
  }

  for (let j = 0; j <= SEQ_LEN; j++) {
    hPrev[j] = 0;
    fPrev[j] = 0;
    hCurr[j] = 0;
    eCurr[j] = 0;
    fCurr[j] = 0;
  }

  const gapOpen = 6;
  const gapExt = 2;
  let bestScore = 0;
  let bestI = 0;
  let bestJ = 0;
  let scoreAcc = 0;

  for (let i = 1; i <= SEQ_LEN; i++) {
    const aBase = seqA[i - 1] << 2;
    let jStart = i - BAND_W;
    if (jStart < 1) jStart = 1;
    let jEnd = i + BAND_W;
    if (jEnd > SEQ_LEN) jEnd = SEQ_LEN;

    hCurr[jStart - 1] = 0;
    eCurr[jStart - 1] = 0;
    fCurr[jStart - 1] = 0;

    for (let j = jStart; j <= jEnd; j++) {
      const diag = hPrev[j - 1] + SUB_MAT[aBase + seqB[j - 1]];
      let fOpen = hPrev[j] - gapOpen;
      let fExt = fPrev[j] - gapExt;
      let fVal = fOpen > fExt ? fOpen : fExt;
      if (fVal < 0) fVal = 0;

      let eOpen = hCurr[j - 1] - gapOpen;
      let eExt = eCurr[j - 1] - gapExt;
      let eVal = eOpen > eExt ? eOpen : eExt;
      if (eVal < 0) eVal = 0;

      let hVal = diag;
      if (fVal > hVal) hVal = fVal;
      if (eVal > hVal) hVal = eVal;
      if (hVal < 0) hVal = 0;

      hCurr[j] = hVal;
      eCurr[j] = eVal;
      fCurr[j] = fVal;

      if (hVal > bestScore) {
        bestScore = hVal;
        bestI = i;
        bestJ = j;
      }
      scoreAcc = (scoreAcc + hVal) | 0;
    }

    for (let j = jStart; j <= jEnd; j++) {
      hPrev[j] = hCurr[j];
      fPrev[j] = fCurr[j];
    }
    if (jEnd < SEQ_LEN) {
      hPrev[jEnd + 1] = 0;
      fPrev[jEnd + 1] = 0;
    }
  }

  return ((bestScore * 131071) ^ (bestI * 65537) ^ (bestJ * 257) ^ scoreAcc) >>> 0;
}

function __workloadChecksum() {
  initSubMatrix();
  let hash = 2166136261 >>> 0;
  for (let p = 0; p < N_PAIRS; p++) {
    const res = alignPair((0x9e3779b9 + Math.imul(p + 1, 0x85ebca6b)) >>> 0);
    hash = Math.imul(hash ^ (res & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((res >>> 16) & 0xffff), 16777619) >>> 0;
  }
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
