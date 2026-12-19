// Type II Restriction Enzyme recognition motifs (IUPAC 4-bit base masks),
// cut offsets, KMP failure functions, and Shift-And bitmask tables.

export const NUM_ENZYMES: i32 = 10;
export const MAX_MOTIF_LEN: i32 = 8;

// Base encoding: 0=A (mask 1), 1=C (mask 2), 2=G (mask 4), 3=T (mask 8)
// IUPAC masks: R=A|G(5), Y=C|T(10), W=A|T(9), S=C|G(6), N=15
const A: u8 = 1;
const C: u8 = 2;
const G: u8 = 4;
const T: u8 = 8;
const R: u8 = 5;
const Y: u8 = 10;

// Motif lengths
const ENZ_LEN: usize = memory.data<i32>([6, 6, 6, 6, 6, 6, 6, 6, 8, 6]);
// 5'-strand cut offset within motif
const ENZ_CUT: usize = memory.data<i32>([1, 1, 1, 1, 1, 5, 3, 3, 2, 3]);
// Overhang (+4 = 5' overhang, -4 = 3' overhang, 0 = blunt)
const ENZ_OVERHANG: usize = memory.data<i32>([4, 4, 4, 4, 4, -4, 0, 0, 4, 0]);
// Exact vs degenerate flag (1 = exact ACGT for KMP, 0 = IUPAC ambiguous)
const ENZ_EXACT: usize = memory.data<u8>([1, 1, 1, 1, 1, 1, 1, 1, 1, 0]);

// Recognition patterns padded to MAX_MOTIF_LEN=8 (4-bit IUPAC masks)
const ENZ_MOTIFS: usize = memory.data<u8>([
  G, A, A, T, T, C, 0, 0, // 0: EcoRI   G^AATTC
  G, G, A, T, C, C, 0, 0, // 1: BamHI   G^GATCC
  A, A, G, C, T, T, 0, 0, // 2: HindIII A^AGCTT
  C, T, C, G, A, G, 0, 0, // 3: XhoI    C^TCGAG
  A, G, A, T, C, T, 0, 0, // 4: BglII   A^GATCT
  C, T, G, C, A, G, 0, 0, // 5: PstI    CTGCA^G
  G, A, T, A, T, C, 0, 0, // 6: EcoRV   GAT^ATC
  C, C, C, G, G, G, 0, 0, // 7: SmaI    CCC^GGG
  G, C, G, G, C, C, G, C, // 8: NotI    GC^GGCCGC
  G, T, Y, R, A, C, 0, 0  // 9: HindII  GTY^RAC
]);

// Precomputed KMP prefix function tables: NUM_ENZYMES * MAX_MOTIF_LEN * 4
const KMP_PI: usize = memory.data(NUM_ENZYMES * MAX_MOTIF_LEN * 4);
// Exact base (0..3) array for KMP
const EXACT_BASE: usize = memory.data(NUM_ENZYMES * MAX_MOTIF_LEN);

// Shift-And bitmask tables: NUM_ENZYMES * 4 * sizeof(u32) (4 bases: A,C,G,T)
const SA_MASK: usize = memory.data(NUM_ENZYMES * 4 * 4);

function maskToBase(m: u8): u8 {
  if (m == 1) return 0;
  if (m == 2) return 1;
  if (m == 4) return 2;
  return 3;
}

export function getEnzymeLen(e: i32): i32 {
  return load<i32>(ENZ_LEN + <usize>(e << 2));
}

export function getEnzymeCut(e: i32): i32 {
  return load<i32>(ENZ_CUT + <usize>(e << 2));
}

export function getEnzymeOverhang(e: i32): i32 {
  return load<i32>(ENZ_OVERHANG + <usize>(e << 2));
}

export function isEnzymeExact(e: i32): bool {
  return load<u8>(ENZ_EXACT + <usize>e) != 0;
}

export function getEnzymePatternMask(e: i32, pos: i32): u8 {
  return load<u8>(ENZ_MOTIFS + <usize>(e * MAX_MOTIF_LEN + pos));
}

export function initEnzymeTables(): void {
  for (let e: i32 = 0; e < NUM_ENZYMES; e++) {
    const mLen = getEnzymeLen(e);

    // Build Shift-And bitmasks for A, C, G, T
    for (let b: i32 = 0; b < 4; b++) {
      let bitmask: u32 = 0;
      const bFlag: i32 = 1 << b;
      for (let i: i32 = 0; i < mLen; i++) {
        const pat = <i32>load<u8>(ENZ_MOTIFS + <usize>(e * MAX_MOTIF_LEN + i));
        if ((pat & bFlag) != 0) {
          bitmask |= (<u32>1) << i;
        }
      }
      store<u32>(SA_MASK + <usize>(((e << 2) + b) << 2), bitmask);
    }

    // Build KMP failure table for exact motifs
    if (isEnzymeExact(e)) {
      const baseOff = e * MAX_MOTIF_LEN;
      for (let i: i32 = 0; i < mLen; i++) {
        const pat = load<u8>(ENZ_MOTIFS + <usize>(baseOff + i));
        store<u8>(EXACT_BASE + <usize>(baseOff + i), maskToBase(pat));
      }
      store<i32>(KMP_PI + <usize>(baseOff << 2), 0);
      let k: i32 = 0;
      for (let q: i32 = 1; q < mLen; q++) {
        const patQ = load<u8>(EXACT_BASE + <usize>(baseOff + q));
        while (k > 0 && load<u8>(EXACT_BASE + <usize>(baseOff + k)) != patQ) {
          k = load<i32>(KMP_PI + <usize>((baseOff + k - 1) << 2));
        }
        if (load<u8>(EXACT_BASE + <usize>(baseOff + k)) == patQ) {
          k++;
        }
        store<i32>(KMP_PI + <usize>((baseOff + q) << 2), k);
      }
    }
  }
}

// KMP exact matcher scanning linear or circular DNA buffer of length seqLen.
// Writes cut positions into outCuts (maxOut capacity) and returns cut count.
export function kmpFindCuts(
  e: i32,
  seqPtr: usize,
  seqLen: i32,
  circular: bool,
  outCuts: usize,
  maxOut: i32
): i32 {
  const mLen = getEnzymeLen(e);
  const cutOff = getEnzymeCut(e);
  const baseOff = e * MAX_MOTIF_LEN;
  const scanLen = circular ? seqLen + mLen - 1 : seqLen;

  let q: i32 = 0;
  let count: i32 = 0;

  for (let i: i32 = 0; i < scanLen; i++) {
    const idx = i < seqLen ? i : i - seqLen;
    const ch = load<u8>(seqPtr + <usize>idx);
    while (q > 0 && load<u8>(EXACT_BASE + <usize>(baseOff + q)) != ch) {
      q = load<i32>(KMP_PI + <usize>((baseOff + q - 1) << 2));
    }
    if (load<u8>(EXACT_BASE + <usize>(baseOff + q)) == ch) {
      q++;
    }
    if (q == mLen) {
      const startPos = i - mLen + 1;
      if (startPos < seqLen) {
        let cutPos = startPos + cutOff;
        if (cutPos >= seqLen) cutPos -= seqLen;
        if (count < maxOut) {
          store<i32>(outCuts + <usize>(count << 2), cutPos);
          count++;
        }
      }
      q = load<i32>(KMP_PI + <usize>((baseOff + q - 1) << 2));
    }
  }
  return count;
}

// Shift-And bitmask matcher supporting IUPAC degenerate bases (e.g., HindII GTYRAC).
export function shiftAndFindCuts(
  e: i32,
  seqPtr: usize,
  seqLen: i32,
  circular: bool,
  outCuts: usize,
  maxOut: i32
): i32 {
  const mLen = getEnzymeLen(e);
  const cutOff = getEnzymeCut(e);
  const matchBit: u32 = (<u32>1) << (mLen - 1);
  const saBase = e << 2;
  const scanLen = circular ? seqLen + mLen - 1 : seqLen;

  let state: u32 = 0;
  let count: i32 = 0;

  for (let i: i32 = 0; i < scanLen; i++) {
    const idx = i < seqLen ? i : i - seqLen;
    const ch = <i32>load<u8>(seqPtr + <usize>idx);
    const bMask = load<u32>(SA_MASK + <usize>((saBase + ch) << 2));
    state = ((state << 1) | 1) & bMask;
    if ((state & matchBit) != 0) {
      const startPos = i - mLen + 1;
      if (startPos < seqLen) {
        let cutPos = startPos + cutOff;
        if (cutPos >= seqLen) cutPos -= seqLen;
        if (count < maxOut) {
          store<i32>(outCuts + <usize>(count << 2), cutPos);
          count++;
        }
      }
    }
  }
  return count;
}
