// SAM/BAM CIGAR (MIDNSHP=X) and MD:Z auxiliary tag parser using static memory buffers.

export const MAX_CIGAR_OPS: i32 = 256;

// Static buffers for parsed CIGAR operations: [opCode: u8, opLen: u32]
const opCodesPtr: usize = memory.data(256);
const opLensPtr: usize = memory.data(256 * 4);
// Static stats array (18 x u32):
// [0]=opCount, [1]=refConsumed, [2]=queryConsumed, [3]=alignedBases,
// [4]=softClipped, [5]=hardClipped, [6]=insEvents, [7]=insBases,
// [8]=delEvents, [9]=delBases, [10]=intronBases, [11]=padBases,
// [12]=exactMatches, [13]=seqMismatches, [14]=mdRefMatches,
// [15]=mdMismatches, [16]=mdDelEvents, [17]=mdDelBases
const statsPtr: usize = memory.data(18 * 4);

export const STAT_OP_COUNT: i32 = 0;
export const STAT_REF_CONSUMED: i32 = 1;
export const STAT_QUERY_CONSUMED: i32 = 2;
export const STAT_ALIGNED_BASES: i32 = 3;
export const STAT_SOFT_CLIPPED: i32 = 4;
export const STAT_HARD_CLIPPED: i32 = 5;
export const STAT_INS_EVENTS: i32 = 6;
export const STAT_INS_BASES: i32 = 7;
export const STAT_DEL_EVENTS: i32 = 8;
export const STAT_DEL_BASES: i32 = 9;
export const STAT_INTRON_BASES: i32 = 10;
export const STAT_PAD_BASES: i32 = 11;
export const STAT_EXACT_MATCHES: i32 = 12;
export const STAT_SEQ_MISMATCHES: i32 = 13;
export const STAT_MD_REF_MATCHES: i32 = 14;
export const STAT_MD_MISMATCHES: i32 = 15;
export const STAT_MD_DEL_EVENTS: i32 = 16;
export const STAT_MD_DEL_BASES: i32 = 17;

@inline
export function getStat(idx: i32): u32 {
  return load<u32>(statsPtr + (<usize>idx << 2));
}

@inline
function setStat(idx: i32, val: u32): void {
  store<u32>(statsPtr + (<usize>idx << 2), val);
}

@inline
function addStat(idx: i32, delta: u32): void {
  const off = statsPtr + (<usize>idx << 2);
  store<u32>(off, load<u32>(off) + delta);
}

@inline
export function getOpCode(idx: i32): u8 {
  return load<u8>(opCodesPtr + <usize>idx);
}

@inline
export function getOpLen(idx: i32): u32 {
  return load<u32>(opLensPtr + (<usize>idx << 2));
}

export function resetStats(): void {
  for (let i: i32 = 0; i < 18; i++) {
    setStat(i, 0);
  }
}

export function parseCigar(cigar: string): bool {
  for (let i: i32 = 0; i < 14; i++) {
    setStat(i, 0);
  }
  const n = cigar.length;
  if (n == 0) return false;
  if (n == 1 && cigar.charCodeAt(0) == 42 /* '*' */) {
    return true;
  }

  let opIdx: i32 = 0;
  let num: u32 = 0;
  let hasDigits = false;

  for (let i: i32 = 0; i < n; i++) {
    const ch = cigar.charCodeAt(i);
    if (ch >= 48 && ch <= 57) {
      num = num * 10 + <u32>(ch - 48);
      hasDigits = true;
    } else {
      if (!hasDigits || num == 0 || opIdx >= MAX_CIGAR_OPS) {
        return false;
      }
      store<u8>(opCodesPtr + <usize>opIdx, <u8>ch);
      store<u32>(opLensPtr + (<usize>opIdx << 2), num);
      opIdx++;

      // MIDNSHP=X classification per SAMv1 specification
      if (ch == 77 /* 'M' */) {
        addStat(STAT_REF_CONSUMED, num);
        addStat(STAT_QUERY_CONSUMED, num);
        addStat(STAT_ALIGNED_BASES, num);
      } else if (ch == 73 /* 'I' */) {
        addStat(STAT_QUERY_CONSUMED, num);
        addStat(STAT_INS_EVENTS, 1);
        addStat(STAT_INS_BASES, num);
      } else if (ch == 68 /* 'D' */) {
        addStat(STAT_REF_CONSUMED, num);
        addStat(STAT_DEL_EVENTS, 1);
        addStat(STAT_DEL_BASES, num);
      } else if (ch == 78 /* 'N' */) {
        addStat(STAT_REF_CONSUMED, num);
        addStat(STAT_INTRON_BASES, num);
      } else if (ch == 83 /* 'S' */) {
        addStat(STAT_QUERY_CONSUMED, num);
        addStat(STAT_SOFT_CLIPPED, num);
      } else if (ch == 72 /* 'H' */) {
        addStat(STAT_HARD_CLIPPED, num);
      } else if (ch == 80 /* 'P' */) {
        addStat(STAT_PAD_BASES, num);
      } else if (ch == 61 /* '=' */) {
        addStat(STAT_REF_CONSUMED, num);
        addStat(STAT_QUERY_CONSUMED, num);
        addStat(STAT_ALIGNED_BASES, num);
        addStat(STAT_EXACT_MATCHES, num);
      } else if (ch == 88 /* 'X' */) {
        addStat(STAT_REF_CONSUMED, num);
        addStat(STAT_QUERY_CONSUMED, num);
        addStat(STAT_ALIGNED_BASES, num);
        addStat(STAT_SEQ_MISMATCHES, num);
      } else {
        return false;
      }

      num = 0;
      hasDigits = false;
    }
  }

  if (hasDigits) return false;
  setStat(STAT_OP_COUNT, <u32>opIdx);
  return true;
}

export function parseMdTag(mdTag: string): bool {
  setStat(STAT_MD_REF_MATCHES, 0);
  setStat(STAT_MD_MISMATCHES, 0);
  setStat(STAT_MD_DEL_EVENTS, 0);
  setStat(STAT_MD_DEL_BASES, 0);

  let i: i32 = 0;
  const n = mdTag.length;
  // Strip optional "MD:Z:" prefix
  if (
    n >= 5 &&
    mdTag.charCodeAt(0) == 77 &&
    mdTag.charCodeAt(1) == 68 &&
    mdTag.charCodeAt(2) == 58 &&
    mdTag.charCodeAt(3) == 90 &&
    mdTag.charCodeAt(4) == 58
  ) {
    i = 5;
  }
  if (i >= n) return false;

  while (i < n) {
    const ch = mdTag.charCodeAt(i);
    if (ch >= 48 && ch <= 57) {
      let run: u32 = 0;
      while (i < n) {
        const d = mdTag.charCodeAt(i);
        if (d < 48 || d > 57) break;
        run = run * 10 + <u32>(d - 48);
        i++;
      }
      addStat(STAT_MD_REF_MATCHES, run);
    } else if (ch == 94 /* '^' */) {
      i++;
      let delLen: u32 = 0;
      while (i < n) {
        const b = mdTag.charCodeAt(i);
        if ((b >= 65 && b <= 90) || (b >= 97 && b <= 122)) {
          delLen++;
          i++;
        } else {
          break;
        }
      }
      if (delLen == 0) return false;
      addStat(STAT_MD_DEL_EVENTS, 1);
      addStat(STAT_MD_DEL_BASES, delLen);
    } else if ((ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122)) {
      addStat(STAT_MD_MISMATCHES, 1);
      i++;
    } else {
      return false;
    }
  }
  return true;
}

export function computeEditDistanceNm(): u32 {
  const ins = getStat(STAT_INS_BASES);
  const del = getStat(STAT_DEL_BASES);
  const mm = getStat(STAT_MD_MISMATCHES);
  const seqMm = getStat(STAT_SEQ_MISMATCHES);
  const effectiveMm = mm > seqMm ? mm : seqMm;
  return ins + del + effectiveMm;
}

export function computeIdentityPerMille(): u32 {
  const aligned = getStat(STAT_ALIGNED_BASES);
  if (aligned == 0) return 0;
  const mm = getStat(STAT_MD_MISMATCHES);
  const seqMm = getStat(STAT_SEQ_MISMATCHES);
  const effectiveMm = mm > seqMm ? mm : seqMm;
  const matches = aligned > effectiveMm ? aligned - effectiveMm : 0;
  return (matches * 1000) / aligned;
}

export function computeQueryCoveragePerMille(): u32 {
  const queryLen = getStat(STAT_QUERY_CONSUMED) + getStat(STAT_HARD_CLIPPED);
  if (queryLen == 0) return 0;
  const aligned = getStat(STAT_ALIGNED_BASES) + getStat(STAT_INS_BASES);
  return (aligned * 1000) / queryLen;
}
