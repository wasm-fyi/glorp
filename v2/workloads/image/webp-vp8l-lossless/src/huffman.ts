import { BitReader, BitWriter } from "./bitstream";

// VP8L Canonical Prefix-Code (Huffman) Tables & Meta-Huffman Group Management
// Supports up to 16 Huffman groups, 5 trees per group (Green/Len/Cache, R, B, A, Dist)
// Max alphabet size: 256 + 24 + (1 << 8) = 536 symbols -> use 640 cap

export const HUFF_LUT_BITS: i32 = 9;
export const HUFF_LUT_SIZE: i32 = 1 << HUFF_LUT_BITS; // 512
export const MAX_ALPHABET: i32 = 640;
export const MAX_HUFF_GROUPS: i32 = 16;
export const TREES_PER_GROUP: i32 = 5;
export const MAX_TREES: i32 = MAX_HUFF_GROUPS * TREES_PER_GROUP; // 80

// Flat static storage for Huffman tables (zero GC/heap churn)
// Each tree has:
//   lut[512]: (sym << 8) | len if len <= 9, else 0x80000000 | symOffset
//   slowSym[640], slowLen[640], slowCode[640], slowCount
const HUFF_LUT_BUF: usize = memory.data(MAX_TREES * HUFF_LUT_SIZE * 4);
const HUFF_SLOW_SYM: usize = memory.data(MAX_TREES * MAX_ALPHABET * 2);
const HUFF_SLOW_LEN: usize = memory.data(MAX_TREES * MAX_ALPHABET);
const HUFF_SLOW_CODE: usize = memory.data(MAX_TREES * MAX_ALPHABET * 2);
const HUFF_SLOW_CNT: usize = memory.data(MAX_TREES * 4);
const HUFF_SINGLE_SYM: usize = memory.data(MAX_TREES * 4);

// Scratch arrays for building/encoding Huffman codes
const CODE_LEN_BUF: usize = memory.data(MAX_ALPHABET);
const BL_COUNT: usize = memory.data(32 * 4);
const NEXT_CODE: usize = memory.data(32 * 4);
const CL_CODE_LENS: usize = memory.data(19);
const CL_LUT_BUF: usize = memory.data(128 * 4); // 7-bit LUT for code-length alphabet

// VP8L code-length code order (19 symbols)
const CODE_LENGTH_ORDER: StaticArray<u8> = [
  17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
];

@inline
function reverseBits(val: u32, len: i32): u32 {
  let r: u32 = 0;
  let v: u32 = val;
  for (let i = 0; i < len; i++) {
    r = (r << 1) | (v & 1);
    v >>= 1;
  }
  return r;
}

export function buildCanonicalTree(treeId: i32, codeLensPtr: usize, alphabetSize: i32): void {
  const lutBase: usize = HUFF_LUT_BUF + <usize>(treeId * HUFF_LUT_SIZE * 4);
  const slowSymBase: usize = HUFF_SLOW_SYM + <usize>(treeId * MAX_ALPHABET * 2);
  const slowLenBase: usize = HUFF_SLOW_LEN + <usize>(treeId * MAX_ALPHABET);
  const slowCodeBase: usize = HUFF_SLOW_CODE + <usize>(treeId * MAX_ALPHABET * 2);

  memory.fill(BL_COUNT, 0, 32 * 4);
  let nonZero = 0;
  let singleSym = 0;
  let maxBits = 0;

  for (let i = 0; i < alphabetSize; i++) {
    const l = <i32>load<u8>(codeLensPtr + <usize>i);
    if (l > 0) {
      nonZero++;
      singleSym = i;
      if (l > maxBits) maxBits = l;
      store<i32>(BL_COUNT + <usize>(l * 4), load<i32>(BL_COUNT + <usize>(l * 4)) + 1);
    }
  }

  if (nonZero <= 1) {
    store<i32>(HUFF_SINGLE_SYM + <usize>(treeId * 4), singleSym);
    store<i32>(HUFF_SLOW_CNT + <usize>(treeId * 4), 0);
    return;
  }
  store<i32>(HUFF_SINGLE_SYM + <usize>(treeId * 4), -1);

  let code: u32 = 0;
  store<u32>(NEXT_CODE, 0);
  for (let bits = 1; bits <= 15; bits++) {
    code = (code + <u32>load<i32>(BL_COUNT + <usize>((bits - 1) * 4))) << 1;
    store<u32>(NEXT_CODE + <usize>(bits * 4), code);
  }

  memory.fill(lutBase, 0, HUFF_LUT_SIZE * 4);
  let slowCnt = 0;

  for (let sym = 0; sym < alphabetSize; sym++) {
    const len = <i32>load<u8>(codeLensPtr + <usize>sym);
    if (len == 0) continue;
    const c = load<u32>(NEXT_CODE + <usize>(len * 4));
    store<u32>(NEXT_CODE + <usize>(len * 4), c + 1);
    const rev = reverseBits(c, len);

    if (len <= HUFF_LUT_BITS) {
      const entry: u32 = (<u32>sym << 8) | <u32>len;
      const step: i32 = 1 << len;
      for (let idx = <i32>rev; idx < HUFF_LUT_SIZE; idx += step) {
        store<u32>(lutBase + <usize>(idx * 4), entry);
      }
    } else {
      store<u16>(slowSymBase + <usize>(slowCnt * 2), <u16>sym);
      store<u8>(slowLenBase + <usize>slowCnt, <u8>len);
      store<u16>(slowCodeBase + <usize>(slowCnt * 2), <u16>rev);
      slowCnt++;
    }
  }

  store<i32>(HUFF_SLOW_CNT + <usize>(treeId * 4), slowCnt);
}

@inline
export function readSymbol(br: BitReader, treeId: i32): i32 {
  const single = load<i32>(HUFF_SINGLE_SYM + <usize>(treeId * 4));
  if (single >= 0) return single;

  const peek = <i32>br.peekBits(HUFF_LUT_BITS);
  const entry = load<u32>(HUFF_LUT_BUF + <usize>((treeId * HUFF_LUT_SIZE + peek) * 4));
  if (entry != 0) {
    const len = <i32>(entry & 0xff);
    br.dropBits(len);
    return <i32>(entry >> 8);
  }

  // Slow path for codes > HUFF_LUT_BITS (up to 15 bits)
  const slowCnt = load<i32>(HUFF_SLOW_CNT + <usize>(treeId * 4));
  const slowSymBase = HUFF_SLOW_SYM + <usize>(treeId * MAX_ALPHABET * 2);
  const slowLenBase = HUFF_SLOW_LEN + <usize>(treeId * MAX_ALPHABET);
  const slowCodeBase = HUFF_SLOW_CODE + <usize>(treeId * MAX_ALPHABET * 2);
  const bits15 = br.peekBits(15);

  for (let i = 0; i < slowCnt; i++) {
    const len = <i32>load<u8>(slowLenBase + <usize>i);
    const code = <u32>load<u16>(slowCodeBase + <usize>(i * 2));
    if ((bits15 & ((1 << len) - 1)) == code) {
      br.dropBits(len);
      return <i32>load<u16>(slowSymBase + <usize>(i * 2));
    }
  }
  return 0;
}

function readCodeLengthCodeLengths(br: BitReader): void {
  const numCodeLengths = <i32>br.readBits(4) + 4;
  memory.fill(CL_CODE_LENS, 0, 19);
  for (let i = 0; i < numCodeLengths; i++) {
    const sym = <i32>CODE_LENGTH_ORDER[i];
    store<u8>(CL_CODE_LENS + <usize>sym, <u8>br.readBits(3));
  }

  // Build 7-bit LUT for the 19-symbol code-length tree
  memory.fill(BL_COUNT, 0, 16 * 4);
  let nonZero = 0;
  let singleSym = 0;
  for (let i = 0; i < 19; i++) {
    const l = <i32>load<u8>(CL_CODE_LENS + <usize>i);
    if (l > 0) {
      nonZero++;
      singleSym = i;
      store<i32>(BL_COUNT + <usize>(l * 4), load<i32>(BL_COUNT + <usize>(l * 4)) + 1);
    }
  }
  memory.fill(CL_LUT_BUF, 0, 128 * 4);
  if (nonZero <= 1) {
    const entry: u32 = (<u32>singleSym << 8) | 0;
    for (let idx = 0; idx < 128; idx++) {
      store<u32>(CL_LUT_BUF + <usize>(idx * 4), entry | 0x10000);
    }
    return;
  }

  let code: u32 = 0;
  store<u32>(NEXT_CODE, 0);
  for (let bits = 1; bits <= 7; bits++) {
    code = (code + <u32>load<i32>(BL_COUNT + <usize>((bits - 1) * 4))) << 1;
    store<u32>(NEXT_CODE + <usize>(bits * 4), code);
  }

  for (let sym = 0; sym < 19; sym++) {
    const len = <i32>load<u8>(CL_CODE_LENS + <usize>sym);
    if (len == 0) continue;
    const c = load<u32>(NEXT_CODE + <usize>(len * 4));
    store<u32>(NEXT_CODE + <usize>(len * 4), c + 1);
    const rev = reverseBits(c, len);
    const entry: u32 = (<u32>sym << 8) | <u32>len;
    const step = 1 << len;
    for (let idx = <i32>rev; idx < 128; idx += step) {
      store<u32>(CL_LUT_BUF + <usize>(idx * 4), entry);
    }
  }
}

@inline
function readCodeLengthSymbol(br: BitReader): i32 {
  const peek = <i32>br.peekBits(7);
  const entry = load<u32>(CL_LUT_BUF + <usize>(peek * 4));
  if ((entry & 0x10000) != 0) {
    return <i32>((entry >> 8) & 0xff);
  }
  const len = <i32>(entry & 0xff);
  br.dropBits(len);
  return <i32>((entry >> 8) & 0xff);
}

export function readPrefixCodeTree(br: BitReader, treeId: i32, alphabetSize: i32): void {
  const isSimple = br.readBits(1);
  memory.fill(CODE_LEN_BUF, 0, MAX_ALPHABET);

  if (isSimple == 1) {
    const numSymbols = <i32>br.readBits(1) + 1;
    const isFirst8Bits = br.readBits(1);
    const sym0 = <i32>br.readBits(isFirst8Bits == 1 ? 8 : 1);
    if (numSymbols == 1) {
      store<i32>(HUFF_SINGLE_SYM + <usize>(treeId * 4), sym0);
      store<i32>(HUFF_SLOW_CNT + <usize>(treeId * 4), 0);
      return;
    }
    const sym1 = <i32>br.readBits(8);
    store<u8>(CODE_LEN_BUF + <usize>sym0, 1);
    store<u8>(CODE_LEN_BUF + <usize>sym1, 1);
    buildCanonicalTree(treeId, CODE_LEN_BUF, alphabetSize);
    return;
  }

  readCodeLengthCodeLengths(br);

  let maxSymbol = alphabetSize;
  const useMaxSymbol = br.readBits(1);
  if (useMaxSymbol == 1) {
    const lengthNbits = 2 + 2 * <i32>br.readBits(3);
    maxSymbol = 2 + <i32>br.readBits(lengthNbits);
    if (maxSymbol > alphabetSize) maxSymbol = alphabetSize;
  }

  let prevCodeLen: i32 = 8;
  let sym = 0;
  while (sym < maxSymbol) {
    const code = readCodeLengthSymbol(br);
    if (code < 16) {
      store<u8>(CODE_LEN_BUF + <usize>sym, <u8>code);
      sym++;
      if (code != 0) prevCodeLen = code;
    } else {
      let repeat = 0;
      let val: u8 = 0;
      if (code == 16) {
        repeat = 3 + <i32>br.readBits(2);
        val = <u8>prevCodeLen;
      } else if (code == 17) {
        repeat = 3 + <i32>br.readBits(3);
        val = 0;
      } else {
        repeat = 11 + <i32>br.readBits(7);
        val = 0;
      }
      for (let r = 0; r < repeat && sym < maxSymbol; r++) {
        store<u8>(CODE_LEN_BUF + <usize>sym, val);
        sym++;
      }
    }
  }

  buildCanonicalTree(treeId, CODE_LEN_BUF, alphabetSize);
}

// =========================================================================
// Encoder-side Canonical Prefix Code Builder & Serializer (for real VP8L)
// =========================================================================

const ENC_FREQ: usize = memory.data(MAX_ALPHABET * 4);
const ENC_CODE_LEN: usize = memory.data(MAX_ALPHABET);
const ENC_CODE_BITS: usize = memory.data(MAX_ALPHABET * 2);
const ENC_HEAP: usize = memory.data(MAX_ALPHABET * 2 * 4);
const ENC_PARENT: usize = memory.data(MAX_ALPHABET * 2 * 4);
const ENC_WEIGHT: usize = memory.data(MAX_ALPHABET * 2 * 4);

export function resetFreqs(alphabetSize: i32): void {
  memory.fill(ENC_FREQ, 0, <usize>(alphabetSize * 4));
}

@inline
export function addFreq(sym: i32): void {
  const p = ENC_FREQ + <usize>(sym * 4);
  store<i32>(p, load<i32>(p) + 1);
}

export function buildAndWritePrefixTree(bw: BitWriter, alphabetSize: i32, treeSlot: i32): void {
  // Count active symbols
  let active = 0;
  let s0 = 0;
  let s1 = 0;
  for (let i = 0; i < alphabetSize; i++) {
    if (load<i32>(ENC_FREQ + <usize>(i * 4)) > 0) {
      if (active == 0) s0 = i;
      else if (active == 1) s1 = i;
      active++;
    }
  }

  if (active == 0) {
    // Simple 1-symbol tree for symbol 0
    bw.writeBits(1, 1);
    bw.writeBits(0, 1);
    bw.writeBits(0, 1);
    bw.writeBits(0, 1);
    store<u8>(ENC_CODE_LEN, 0);
    store<u16>(ENC_CODE_BITS, 0);
    return;
  }

  if (active == 1 && s0 < 256) {
    bw.writeBits(1, 1); // is_simple
    bw.writeBits(0, 1); // 1 symbol
    const is8 = s0 > 1 ? 1 : 0;
    bw.writeBits(<u32>is8, 1);
    bw.writeBits(<u32>s0, is8 == 1 ? 8 : 1);
    store<u8>(ENC_CODE_LEN + <usize>s0, 0);
    store<u16>(ENC_CODE_BITS + <usize>(s0 * 2), 0);
    return;
  }

  if (active == 2 && s0 < 256 && s1 < 256) {
    bw.writeBits(1, 1); // is_simple
    bw.writeBits(1, 1); // 2 symbols
    const is8 = s0 > 1 ? 1 : 0;
    bw.writeBits(<u32>is8, 1);
    bw.writeBits(<u32>s0, is8 == 1 ? 8 : 1);
    bw.writeBits(<u32>s1, 8);
    store<u8>(ENC_CODE_LEN + <usize>s0, 1);
    store<u16>(ENC_CODE_BITS + <usize>(s0 * 2), 0);
    store<u8>(ENC_CODE_LEN + <usize>s1, 1);
    store<u16>(ENC_CODE_BITS + <usize>(s1 * 2), 1);
    return;
  }

  // Build length-limited canonical Huffman code lengths (max 15 bits)
  // Using sorted weight reduction / min-heap with length clamping + Kraft repair
  let heapSize = 0;
  for (let i = 0; i < alphabetSize; i++) {
    const f = load<i32>(ENC_FREQ + <usize>(i * 4));
    if (f > 0) {
      store<i32>(ENC_WEIGHT + <usize>(i * 4), f);
      store<i32>(ENC_PARENT + <usize>(i * 4), -1);
      store<i32>(ENC_HEAP + <usize>(heapSize * 4), i);
      heapSize++;
    }
  }

  // Heapify min-heap
  for (let i = (heapSize >> 1) - 1; i >= 0; i--) {
    siftDownHeap(i, heapSize);
  }

  let nextNode = alphabetSize;
  while (heapSize > 1) {
    const a = load<i32>(ENC_HEAP);
    heapSize--;
    store<i32>(ENC_HEAP, load<i32>(ENC_HEAP + <usize>(heapSize * 4)));
    siftDownHeap(0, heapSize);

    const b = load<i32>(ENC_HEAP);
    const parent = nextNode++;
    store<i32>(ENC_PARENT + <usize>(a * 4), parent);
    store<i32>(ENC_PARENT + <usize>(b * 4), parent);
    store<i32>(ENC_PARENT + <usize>(parent * 4), -1);
    store<i32>(
      ENC_WEIGHT + <usize>(parent * 4),
      load<i32>(ENC_WEIGHT + <usize>(a * 4)) + load<i32>(ENC_WEIGHT + <usize>(b * 4))
    );
    store<i32>(ENC_HEAP, parent);
    siftDownHeap(0, heapSize);
  }

  memory.fill(ENC_CODE_LEN, 0, <usize>alphabetSize);
  let maxLen = 0;
  for (let i = 0; i < alphabetSize; i++) {
    if (load<i32>(ENC_FREQ + <usize>(i * 4)) == 0) continue;
    let d = 0;
    let cur = i;
    while (load<i32>(ENC_PARENT + <usize>(cur * 4)) >= 0) {
      d++;
      cur = load<i32>(ENC_PARENT + <usize>(cur * 4));
    }
    if (d == 0) d = 1;
    if (d > 15) d = 15;
    if (d > maxLen) maxLen = d;
    store<u8>(ENC_CODE_LEN + <usize>i, <u8>d);
  }

  // Ensure Kraft inequality <= 1 (if any length was clamped to 15, repair tree)
  let kraft: i32 = 0;
  for (let i = 0; i < alphabetSize; i++) {
    const l = <i32>load<u8>(ENC_CODE_LEN + <usize>i);
    if (l > 0) kraft += 1 << (15 - l);
  }
  while (kraft > (1 << 15)) {
    // Lengthen a shorter symbol by 1 bit
    for (let l = 1; l < 15 && kraft > (1 << 15); l++) {
      for (let i = 0; i < alphabetSize && kraft > (1 << 15); i++) {
        if (<i32>load<u8>(ENC_CODE_LEN + <usize>i) == l) {
          store<u8>(ENC_CODE_LEN + <usize>i, <u8>(l + 1));
          kraft -= 1 << (15 - l - 1);
        }
      }
    }
  }
  while (kraft < (1 << 15)) {
    // Shorten a longer symbol by 1 bit
    let changed = false;
    for (let l = 15; l > 1 && !changed; l--) {
      for (let i = 0; i < alphabetSize; i++) {
        if (<i32>load<u8>(ENC_CODE_LEN + <usize>i) == l) {
          const gain = 1 << (15 - l);
          if (kraft + gain <= (1 << 15)) {
            store<u8>(ENC_CODE_LEN + <usize>i, <u8>(l - 1));
            kraft += gain;
            changed = true;
            break;
          }
        }
      }
    }
    if (!changed) break;
  }

  // Assign canonical reversed codes
  memory.fill(BL_COUNT, 0, 16 * 4);
  for (let i = 0; i < alphabetSize; i++) {
    const l = <i32>load<u8>(ENC_CODE_LEN + <usize>i);
    if (l > 0) store<i32>(BL_COUNT + <usize>(l * 4), load<i32>(BL_COUNT + <usize>(l * 4)) + 1);
  }
  let code: u32 = 0;
  store<u32>(NEXT_CODE, 0);
  for (let bits = 1; bits <= 15; bits++) {
    code = (code + <u32>load<i32>(BL_COUNT + <usize>((bits - 1) * 4))) << 1;
    store<u32>(NEXT_CODE + <usize>(bits * 4), code);
  }
  for (let i = 0; i < alphabetSize; i++) {
    const l = <i32>load<u8>(ENC_CODE_LEN + <usize>i);
    if (l > 0) {
      const c = load<u32>(NEXT_CODE + <usize>(l * 4));
      store<u32>(NEXT_CODE + <usize>(l * 4), c + 1);
      store<u16>(ENC_CODE_BITS + <usize>(i * 2), <u16>reverseBits(c, l));
    }
  }

  // Write normal prefix code header using fixed 4-bit / 5-bit code-length codes (all 19 symbols with len=4 or 5)
  bw.writeBits(0, 1); // is_simple = 0
  bw.writeBits(15, 4); // num_code_lengths = 19 (4 + 15)
  // Give symbols 0..15 length 4 (code 0..15), and symbols 16..18 unused (0)
  for (let i = 0; i < 19; i++) {
    const sym = <i32>CODE_LENGTH_ORDER[i];
    const clLen: u32 = sym < 16 ? 4 : 0;
    bw.writeBits(clLen, 3);
  }
  bw.writeBits(0, 1); // use_max_symbol = 0 (decode full alphabetSize)

  for (let i = 0; i < alphabetSize; i++) {
    const l = <i32>load<u8>(ENC_CODE_LEN + <usize>i);
    bw.writeBits(reverseBits(<u32>l, 4), 4);
  }

  // Cache encoded table into treeSlot for encoder symbol emission
  const slotLenBase = HUFF_SLOW_LEN + <usize>(treeSlot * MAX_ALPHABET);
  const slotCodeBase = HUFF_SLOW_CODE + <usize>(treeSlot * MAX_ALPHABET * 2);
  memory.copy(slotLenBase, ENC_CODE_LEN, <usize>alphabetSize);
  memory.copy(slotCodeBase, ENC_CODE_BITS, <usize>(alphabetSize * 2));
}

@inline
export function writeSymbol(bw: BitWriter, treeSlot: i32, sym: i32): void {
  const len = <i32>load<u8>(HUFF_SLOW_LEN + <usize>(treeSlot * MAX_ALPHABET + sym));
  if (len == 0) return;
  const bits = <u32>load<u16>(HUFF_SLOW_CODE + <usize>((treeSlot * MAX_ALPHABET + sym) * 2));
  bw.writeBits(bits, len);
}

function siftDownHeap(idx: i32, size: i32): void {
  let i = idx;
  while (true) {
    let smallest = i;
    const l = (i << 1) + 1;
    const r = l + 1;
    if (l < size) {
      const nl = load<i32>(ENC_HEAP + <usize>(l * 4));
      const ns = load<i32>(ENC_HEAP + <usize>(smallest * 4));
      if (load<i32>(ENC_WEIGHT + <usize>(nl * 4)) < load<i32>(ENC_WEIGHT + <usize>(ns * 4))) {
        smallest = l;
      }
    }
    if (r < size) {
      const nr = load<i32>(ENC_HEAP + <usize>(r * 4));
      const ns = load<i32>(ENC_HEAP + <usize>(smallest * 4));
      if (load<i32>(ENC_WEIGHT + <usize>(nr * 4)) < load<i32>(ENC_WEIGHT + <usize>(ns * 4))) {
        smallest = r;
      }
    }
    if (smallest == i) break;
    const tmp = load<i32>(ENC_HEAP + <usize>(i * 4));
    store<i32>(ENC_HEAP + <usize>(i * 4), load<i32>(ENC_HEAP + <usize>(smallest * 4)));
    store<i32>(ENC_HEAP + <usize>(smallest * 4), tmp);
    i = smallest;
  }
}
