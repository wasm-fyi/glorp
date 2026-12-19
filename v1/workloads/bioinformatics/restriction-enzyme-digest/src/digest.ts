import {
  NUM_ENZYMES,
  getEnzymeLen,
  getEnzymeOverhang,
  getEnzymePatternMask,
  isEnzymeExact,
  kmpFindCuts,
  shiftAndFindCuts
} from "./enzymes";

export const MAX_SEQ_LEN: i32 = 8192;
const MAX_CUTS: i32 = 1024;
const MAX_FRAGS: i32 = 1024;

// DNA plasmid / construct buffer (0=A, 1=C, 2=G, 3=T)
const SEQ_BUF: usize = memory.data(MAX_SEQ_LEN);

// Cut event table: position + enzyme id
const CUT_POS: usize = memory.data(MAX_CUTS * 4);
const CUT_ENZ: usize = memory.data(MAX_CUTS * 4);
const TMP_CUTS: usize = memory.data(MAX_CUTS * 4);

// Fragment table: length, start, leftEnz, rightEnz
const FRAG_LEN: usize = memory.data(MAX_FRAGS * 4);
const FRAG_START: usize = memory.data(MAX_FRAGS * 4);
const FRAG_LEFT_ENZ: usize = memory.data(MAX_FRAGS * 4);
const FRAG_RIGHT_ENZ: usize = memory.data(MAX_FRAGS * 4);

// Gel mobility ladder bins (12 bins from <100bp to >4000bp)
const GEL_BINS: usize = memory.data(12 * 4);

function splitmix64(state: u64): u64 {
  let z = state + 0x9E3779B97F4A7C15;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function firstBaseFromMask(mask: u8, rng: u64): u8 {
  // Choose deterministically among matching IUPAC bases
  const m: i32 = <i32>mask;
  let cnt: i32 = 0;
  for (let b: i32 = 0; b < 4; b++) {
    if ((m & (1 << b)) != 0) cnt++;
  }
  let pick = <i32>(rng % <u64>cnt);
  for (let b: i32 = 0; b < 4; b++) {
    if ((m & (1 << b)) != 0) {
      if (pick == 0) return <u8>b;
      pick--;
    }
  }
  return 0;
}

function generateConstruct(constructIdx: i32, seqLen: i32, circular: bool): void {
  let rng: u64 = 0xD1B54A32D192ED03 ^ (<u64>constructIdx * 0x9E3779B97F4A7C15);

  for (let i: i32 = 0; i < seqLen; i++) {
    rng = splitmix64(rng);
    // Realistic plasmid GC content (~51%)
    const u = <i32>(rng & 1023);
    let b: u8 = 0;
    if (u < 250) b = 0;
    else if (u < 512) b = 1;
    else if (u < 774) b = 2;
    else b = 3;
    store<u8>(SEQ_BUF + <usize>i, b);
  }

  // Plant MCS polylinker near offset 120 and across origin if circular
  let mcsPos: i32 = 120;
  for (let e: i32 = 0; e < NUM_ENZYMES; e++) {
    const mLen = getEnzymeLen(e);
    if (mcsPos + mLen < seqLen) {
      for (let k: i32 = 0; k < mLen; k++) {
        rng = splitmix64(rng);
        const mask = getEnzymePatternMask(e, k);
        store<u8>(SEQ_BUF + <usize>(mcsPos + k), firstBaseFromMask(mask, rng));
      }
      mcsPos += mLen + 6 + (e & 3);
    }
  }

  // Plant additional scattered recognition sites including across circular origin
  const extraSites = 14 + (constructIdx * 3);
  for (let s: i32 = 0; s < extraSites; s++) {
    rng = splitmix64(rng);
    const e = <i32>((rng >> 8) % <u64>NUM_ENZYMES);
    const mLen = getEnzymeLen(e);
    let pos = <i32>((rng >> 16) % <u64>seqLen);
    if (s == 0 && circular) {
      // Force site straddling origin (seqLen - 2 .. 3)
      pos = seqLen - 2;
    } else if (!circular && pos + mLen >= seqLen) {
      pos = seqLen - mLen - 1;
    }
    for (let k: i32 = 0; k < mLen; k++) {
      rng = splitmix64(rng);
      const mask = getEnzymePatternMask(e, k);
      const idx = (pos + k) % seqLen;
      store<u8>(SEQ_BUF + <usize>idx, firstBaseFromMask(mask, rng));
    }
  }
}

function sortCutsByPos(n: i32): void {
  // Insertion sort (fast for ~10-100 cuts)
  for (let i: i32 = 1; i < n; i++) {
    const p = load<i32>(CUT_POS + <usize>(i << 2));
    const e = load<i32>(CUT_ENZ + <usize>(i << 2));
    let j = i - 1;
    while (j >= 0 && load<i32>(CUT_POS + <usize>(j << 2)) > p) {
      store<i32>(CUT_POS + <usize>((j + 1) << 2), load<i32>(CUT_POS + <usize>(j << 2)));
      store<i32>(CUT_ENZ + <usize>((j + 1) << 2), load<i32>(CUT_ENZ + <usize>(j << 2)));
      j--;
    }
    store<i32>(CUT_POS + <usize>((j + 1) << 2), p);
    store<i32>(CUT_ENZ + <usize>((j + 1) << 2), e);
  }
}

function sortFragsDesc(lo: i32, hi: i32): void {
  if (hi - lo <= 16) {
    for (let i: i32 = lo + 1; i <= hi; i++) {
      const fl = load<i32>(FRAG_LEN + <usize>(i << 2));
      const fs = load<i32>(FRAG_START + <usize>(i << 2));
      const fle = load<i32>(FRAG_LEFT_ENZ + <usize>(i << 2));
      const fre = load<i32>(FRAG_RIGHT_ENZ + <usize>(i << 2));
      let j = i - 1;
      while (j >= lo) {
        const jl = load<i32>(FRAG_LEN + <usize>(j << 2));
        const js = load<i32>(FRAG_START + <usize>(j << 2));
        if (jl > fl || (jl == fl && js <= fs)) break;
        store<i32>(FRAG_LEN + <usize>((j + 1) << 2), jl);
        store<i32>(FRAG_START + <usize>((j + 1) << 2), js);
        store<i32>(FRAG_LEFT_ENZ + <usize>((j + 1) << 2), load<i32>(FRAG_LEFT_ENZ + <usize>(j << 2)));
        store<i32>(FRAG_RIGHT_ENZ + <usize>((j + 1) << 2), load<i32>(FRAG_RIGHT_ENZ + <usize>(j << 2)));
        j--;
      }
      store<i32>(FRAG_LEN + <usize>((j + 1) << 2), fl);
      store<i32>(FRAG_START + <usize>((j + 1) << 2), fs);
      store<i32>(FRAG_LEFT_ENZ + <usize>((j + 1) << 2), fle);
      store<i32>(FRAG_RIGHT_ENZ + <usize>((j + 1) << 2), fre);
    }
    return;
  }

  const mid = lo + ((hi - lo) >> 1);
  const pivotLen = load<i32>(FRAG_LEN + <usize>(mid << 2));
  const pivotStart = load<i32>(FRAG_START + <usize>(mid << 2));
  let i = lo;
  let j = hi;
  while (i <= j) {
    while (true) {
      const il = load<i32>(FRAG_LEN + <usize>(i << 2));
      const is_ = load<i32>(FRAG_START + <usize>(i << 2));
      if (il > pivotLen || (il == pivotLen && is_ < pivotStart)) i++;
      else break;
    }
    while (true) {
      const jl = load<i32>(FRAG_LEN + <usize>(j << 2));
      const js = load<i32>(FRAG_START + <usize>(j << 2));
      if (jl < pivotLen || (jl == pivotLen && js > pivotStart)) j--;
      else break;
    }
    if (i <= j) {
      const tl = load<i32>(FRAG_LEN + <usize>(i << 2));
      const ts = load<i32>(FRAG_START + <usize>(i << 2));
      const tle = load<i32>(FRAG_LEFT_ENZ + <usize>(i << 2));
      const tre = load<i32>(FRAG_RIGHT_ENZ + <usize>(i << 2));

      store<i32>(FRAG_LEN + <usize>(i << 2), load<i32>(FRAG_LEN + <usize>(j << 2)));
      store<i32>(FRAG_START + <usize>(i << 2), load<i32>(FRAG_START + <usize>(j << 2)));
      store<i32>(FRAG_LEFT_ENZ + <usize>(i << 2), load<i32>(FRAG_LEFT_ENZ + <usize>(j << 2)));
      store<i32>(FRAG_RIGHT_ENZ + <usize>(i << 2), load<i32>(FRAG_RIGHT_ENZ + <usize>(j << 2)));

      store<i32>(FRAG_LEN + <usize>(j << 2), tl);
      store<i32>(FRAG_START + <usize>(j << 2), ts);
      store<i32>(FRAG_LEFT_ENZ + <usize>(j << 2), tle);
      store<i32>(FRAG_RIGHT_ENZ + <usize>(j << 2), tre);
      i++;
      j--;
    }
  }
  if (lo < j) sortFragsDesc(lo, j);
  if (i < hi) sortFragsDesc(i, hi);
}

function gelBinForLength(len: i32): i32 {
  if (len < 100) return 0;
  if (len < 200) return 1;
  if (len < 350) return 2;
  if (len < 500) return 3;
  if (len < 750) return 4;
  if (len < 1000) return 5;
  if (len < 1500) return 6;
  if (len < 2000) return 7;
  if (len < 3000) return 8;
  if (len < 4000) return 9;
  if (len < 6000) return 10;
  return 11;
}

function runSingleDigest(enzymeMask: u32, seqLen: i32, circular: bool): u64 {
  let totalCuts: i32 = 0;

  for (let e: i32 = 0; e < NUM_ENZYMES; e++) {
    if ((enzymeMask & ((<u32>1) << e)) == 0) continue;

    // Use Shift-And for all enzymes; cross-check KMP for exact enzymes
    const nSa = shiftAndFindCuts(e, SEQ_BUF, seqLen, circular, TMP_CUTS, MAX_CUTS - totalCuts);
    if (isEnzymeExact(e)) {
      const nKmp = kmpFindCuts(e, SEQ_BUF, seqLen, circular, CUT_POS + <usize>(totalCuts << 2), MAX_CUTS - totalCuts);
      // Consistency check: KMP and Shift-And must agree on cut count
      if (nKmp != nSa) {
        return 0xDEAD0001;
      }
      for (let i: i32 = 0; i < nKmp; i++) {
        store<i32>(CUT_ENZ + <usize>((totalCuts + i) << 2), e);
      }
      totalCuts += nKmp;
    } else {
      for (let i: i32 = 0; i < nSa; i++) {
        store<i32>(CUT_POS + <usize>((totalCuts + i) << 2), load<i32>(TMP_CUTS + <usize>(i << 2)));
        store<i32>(CUT_ENZ + <usize>((totalCuts + i) << 2), e);
      }
      totalCuts += nSa;
    }
  }

  sortCutsByPos(totalCuts);

  // Deduplicate identical cut coordinates (e.g. palindromic overlap)
  let uniqCuts: i32 = 0;
  for (let i: i32 = 0; i < totalCuts; i++) {
    const p = load<i32>(CUT_POS + <usize>(i << 2));
    const e = load<i32>(CUT_ENZ + <usize>(i << 2));
    if (uniqCuts == 0 || load<i32>(CUT_POS + <usize>((uniqCuts - 1) << 2)) != p) {
      store<i32>(CUT_POS + <usize>(uniqCuts << 2), p);
      store<i32>(CUT_ENZ + <usize>(uniqCuts << 2), e);
      uniqCuts++;
    }
  }

  // Assemble fragment table
  let numFrags: i32 = 0;
  if (uniqCuts == 0) {
    store<i32>(FRAG_LEN, seqLen);
    store<i32>(FRAG_START, 0);
    store<i32>(FRAG_LEFT_ENZ, -1);
    store<i32>(FRAG_RIGHT_ENZ, -1);
    numFrags = 1;
  } else if (circular) {
    for (let i: i32 = 0; i < uniqCuts; i++) {
      const p0 = load<i32>(CUT_POS + <usize>(i << 2));
      const e0 = load<i32>(CUT_ENZ + <usize>(i << 2));
      const nextIdx = (i + 1) < uniqCuts ? (i + 1) : 0;
      const p1 = load<i32>(CUT_POS + <usize>(nextIdx << 2));
      const e1 = load<i32>(CUT_ENZ + <usize>(nextIdx << 2));
      const fragLen = nextIdx > 0 ? (p1 - p0) : (seqLen - p0 + p1);
      if (numFrags < MAX_FRAGS) {
        store<i32>(FRAG_LEN + <usize>(numFrags << 2), fragLen);
        store<i32>(FRAG_START + <usize>(numFrags << 2), p0);
        store<i32>(FRAG_LEFT_ENZ + <usize>(numFrags << 2), e0);
        store<i32>(FRAG_RIGHT_ENZ + <usize>(numFrags << 2), e1);
        numFrags++;
      }
    }
  } else {
    // Linear DNA: [0..cut0], [cut0..cut1], ..., [cut_{n-1}..seqLen]
    let prevPos: i32 = 0;
    let prevEnz: i32 = -1;
    for (let i: i32 = 0; i < uniqCuts; i++) {
      const p = load<i32>(CUT_POS + <usize>(i << 2));
      const e = load<i32>(CUT_ENZ + <usize>(i << 2));
      if (p > prevPos && numFrags < MAX_FRAGS) {
        store<i32>(FRAG_LEN + <usize>(numFrags << 2), p - prevPos);
        store<i32>(FRAG_START + <usize>(numFrags << 2), prevPos);
        store<i32>(FRAG_LEFT_ENZ + <usize>(numFrags << 2), prevEnz);
        store<i32>(FRAG_RIGHT_ENZ + <usize>(numFrags << 2), e);
        numFrags++;
      }
      prevPos = p;
      prevEnz = e;
    }
    if (prevPos < seqLen && numFrags < MAX_FRAGS) {
      store<i32>(FRAG_LEN + <usize>(numFrags << 2), seqLen - prevPos);
      store<i32>(FRAG_START + <usize>(numFrags << 2), prevPos);
      store<i32>(FRAG_LEFT_ENZ + <usize>(numFrags << 2), prevEnz);
      store<i32>(FRAG_RIGHT_ENZ + <usize>(numFrags << 2), -1);
      numFrags++;
    }
  }

  // Sort fragments descending by length
  if (numFrags > 1) {
    sortFragsDesc(0, numFrags - 1);
  }

  // Compute N50, gel histogram, and digest checksum
  for (let b: i32 = 0; b < 12; b++) store<i32>(GEL_BINS + <usize>(b << 2), 0);

  let sumLen: i32 = 0;
  for (let i: i32 = 0; i < numFrags; i++) {
    const fl = load<i32>(FRAG_LEN + <usize>(i << 2));
    sumLen += fl;
    const bin = gelBinForLength(fl);
    store<i32>(GEL_BINS + <usize>(bin << 2), load<i32>(GEL_BINS + <usize>(bin << 2)) + 1);
  }

  let acc: i32 = 0;
  let n50: i32 = 0;
  const half = sumLen >> 1;
  for (let i: i32 = 0; i < numFrags; i++) {
    const fl = load<i32>(FRAG_LEN + <usize>(i << 2));
    acc += fl;
    if (acc >= half) {
      n50 = fl;
      break;
    }
  }

  let h: u64 = 14695981039346656037;
  h = (h ^ <u64>(<u32>numFrags)) * 1099511628211;
  h = (h ^ <u64>(<u32>n50)) * 1099511628211;
  h = (h ^ <u64>(<u32>sumLen)) * 1099511628211;

  for (let i: i32 = 0; i < numFrags; i++) {
    const fl = load<i32>(FRAG_LEN + <usize>(i << 2));
    const fs = load<i32>(FRAG_START + <usize>(i << 2));
    const le = load<i32>(FRAG_LEFT_ENZ + <usize>(i << 2));
    const re = load<i32>(FRAG_RIGHT_ENZ + <usize>(i << 2));
    const ovL = le >= 0 ? getEnzymeOverhang(le) + 8 : 0;
    const ovR = re >= 0 ? getEnzymeOverhang(re) + 8 : 0;
    const rec = (<u64>(<u32>fl) << 32) | (<u64>(<u32>fs) << 12) | (<u64>(ovL & 15) << 4) | <u64>(ovR & 15);
    h = (h ^ rec) * 1099511628211;
  }

  for (let b: i32 = 0; b < 12; b++) {
    h = (h ^ <u64>(<u32>load<i32>(GEL_BINS + <usize>(b << 2)))) * 1099511628211;
  }

  return h;
}

export function runDigestSuite(): u64 {
  let checksum: u64 = 14695981039346656037;

  // 6 constructs (alternating circular plasmid and linear BAC fragments)
  const lengths = memory.data<i32>([4096, 5120, 6144, 6656, 7168, 8192]);
  // Enzyme reaction masks: EcoRI, BamHI, HindIII, EcoRI+HindIII, BamHI+NotI+HindII, All-10
  const masks = memory.data<u32>([
    0x001, // EcoRI
    0x002, // BamHI
    0x004, // HindIII
    0x005, // EcoRI + HindIII
    0x302, // BamHI + NotI + HindII (includes IUPAC degenerate HindII)
    0x3FF  // Full 10-enzyme diagnostic digest
  ]);

  for (let c: i32 = 0; c < 6; c++) {
    const seqLen = load<i32>(lengths + <usize>(c << 2));
    const circular = (c & 1) == 0;
    generateConstruct(c, seqLen, circular);

    for (let r: i32 = 0; r < 6; r++) {
      const mask = load<u32>(masks + <usize>(r << 2));
      const dh = runSingleDigest(mask, seqLen, circular);
      if (dh == 0xDEAD0001) return dh;
      checksum = (checksum ^ dh) * 1099511628211;
    }
  }

  return checksum;
}
