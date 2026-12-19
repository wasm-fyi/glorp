import { initQmxTables } from "./qmx_tables";
import { qmxEncode, qmxDecodeSimd, qmxReconstructAndScoreSimd } from "./qmx_codec";

export const NUM_TERMS: i32 = 48;
export const NUM_DOCS: i32 = 8192;
export const MAX_POSTINGS: i32 = 1024;
export const MAX_WORDS_PER_LIST: i32 = 512;

// Compressed inverted index slabs (16-byte aligned)
const TERM_COUNT = memory.data(NUM_TERMS * 4);
const TERM_DOC_SELS = memory.data(NUM_TERMS * 4);
const TERM_DOC_WORDS = memory.data(NUM_TERMS * 4);
const TERM_TF_SELS = memory.data(NUM_TERMS * 4);
const TERM_TF_WORDS = memory.data(NUM_TERMS * 4);
const TERM_IDF = memory.data(NUM_TERMS * 4);

const DOC_SEL_SLAB = memory.data(NUM_TERMS * 256);
const DOC_WORD_SLAB = memory.data(NUM_TERMS * MAX_WORDS_PER_LIST * 16);
const TF_SEL_SLAB = memory.data(NUM_TERMS * 256);
const TF_WORD_SLAB = memory.data(NUM_TERMS * MAX_WORDS_PER_LIST * 16);

// Reference checksums for round-trip verification + scratch decode buffers
const TERM_ORIG_HASH = memory.data(NUM_TERMS * 8);
const TMP_ORIG_DOCS = memory.data(MAX_POSTINGS * 4);
const TMP_DELTAS = memory.data(MAX_POSTINGS * 4);
const TMP_FREQS = memory.data(MAX_POSTINGS * 4);
const DEC_DELTAS = memory.data((MAX_POSTINGS + 64) * 4);
const DEC_FREQS = memory.data((MAX_POSTINGS + 64) * 4);
const DEC_DOCS_A = memory.data((MAX_POSTINGS + 64) * 4);
const DEC_DOCS_B = memory.data((MAX_POSTINGS + 64) * 4);

let rngState: u64 = 0;

@inline
function nextRng(): u64 {
  rngState += 0x9e3779b97f4a7c15;
  let z = rngState;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

@inline
function hashU32Slice(ptr: usize, count: i32): u64 {
  let h: u64 = 0xcbf29ce484222325;
  for (let i: i32 = 0; i < count; i++) {
    h = (h ^ <u64>load<u32>(ptr + <usize>i * 4)) * 0x100000001b3;
  }
  return h;
}

export function buildAndCompressIndex(): u64 {
  initQmxTables();
  rngState = 0x514D585F53494D44;

  let totalBytes: u64 = 0;

  for (let t: i32 = 0; t < NUM_TERMS; t++) {
    // Mix dense posting lists (frequent terms, small gaps) & sparse lists (rare terms, larger gaps)
    const count: i32 = (t % 3 == 0) ? 768 : (t % 3 == 1) ? 384 : 192;
    const maxGap: u64 = (t % 3 == 0) ? 6 : (t % 3 == 1) ? 18 : 42;
    store<i32>(TERM_COUNT + <usize>t * 4, count);
    store<i32>(TERM_IDF + <usize>t * 4, 10 + (t % 31) * 3);

    let doc: u32 = 0;
    for (let i: i32 = 0; i < count; i++) {
      let gap: u32;
      if ((i & 31) < 18 && (t % 3 == 0)) {
        gap = 1; // clustered dense run exercising zero-payload QMX selector 10!
      } else {
        gap = 1 + <u32>(nextRng() % maxGap);
      }
      doc += gap;
      store<u32>(TMP_DELTAS + <usize>i * 4, gap);
      store<u32>(TMP_ORIG_DOCS + <usize>i * 4, doc);
      store<u32>(TMP_FREQS + <usize>i * 4, 1 + <u32>(nextRng() % 14));
    }
    store<u64>(TERM_ORIG_HASH + <usize>t * 8, hashU32Slice(TMP_ORIG_DOCS, count));

    const docSelPtr = DOC_SEL_SLAB + <usize>t * 256;
    const docWordPtr = DOC_WORD_SLAB + <usize>t * MAX_WORDS_PER_LIST * 16;
    const docEnc = qmxEncode(TMP_DELTAS, count, docSelPtr, docWordPtr);
    const docSels = <i32>(docEnc >> 32);
    const docWords = <i32>(docEnc & 0xffffffff);
    store<i32>(TERM_DOC_SELS + <usize>t * 4, docSels);
    store<i32>(TERM_DOC_WORDS + <usize>t * 4, docWords);

    const tfSelPtr = TF_SEL_SLAB + <usize>t * 256;
    const tfWordPtr = TF_WORD_SLAB + <usize>t * MAX_WORDS_PER_LIST * 16;
    const tfEnc = qmxEncode(TMP_FREQS, count, tfSelPtr, tfWordPtr);
    const tfSels = <i32>(tfEnc >> 32);
    const tfWords = <i32>(tfEnc & 0xffffffff);
    store<i32>(TERM_TF_SELS + <usize>t * 4, tfSels);
    store<i32>(TERM_TF_WORDS + <usize>t * 4, tfWords);

    totalBytes += <u64>(docWords + tfWords) * 16 + <u64>((docSels + tfSels + 1) >> 1);
  }

  return totalBytes;
}

function intersectSorted(aPtr: usize, nA: i32, bPtr: usize, nB: i32): u64 {
  let ia: i32 = 0;
  let ib: i32 = 0;
  let hits: u64 = 0;
  let h: u64 = 0;
  while (ia < nA && ib < nB) {
    const da = load<u32>(aPtr + <usize>ia * 4);
    const db = load<u32>(bPtr + <usize>ib * 4);
    if (da == db) {
      hits++;
      h ^= <u64>da * 0x9e3779b97f4a7c15;
      ia++;
      ib++;
    } else if (da < db) {
      ia++;
    } else {
      ib++;
    }
  }
  return (hits << 40) ^ h;
}

export function decodeAndQueryIndex(): u64 {
  let h: u64 = 0xcbf29ce484222325;
  let mismatches: u64 = 0;

  // 1. Decode every posting list via QMX SIMD and verify 100% lossless round-trip
  for (let t: i32 = 0; t < NUM_TERMS; t++) {
    const count = load<i32>(TERM_COUNT + <usize>t * 4);
    const docSels = load<i32>(TERM_DOC_SELS + <usize>t * 4);
    const tfSels = load<i32>(TERM_TF_SELS + <usize>t * 4);

    const nDecD = qmxDecodeSimd(
      DOC_SEL_SLAB + <usize>t * 256,
      docSels,
      DOC_WORD_SLAB + <usize>t * MAX_WORDS_PER_LIST * 16,
      DEC_DELTAS,
      count
    );
    const nDecF = qmxDecodeSimd(
      TF_SEL_SLAB + <usize>t * 256,
      tfSels,
      TF_WORD_SLAB + <usize>t * MAX_WORDS_PER_LIST * 16,
      DEC_FREQS,
      count
    );

    const score = qmxReconstructAndScoreSimd(
      DEC_DELTAS,
      DEC_FREQS,
      DEC_DOCS_A,
      nDecD < nDecF ? nDecD : nDecF,
      load<i32>(TERM_IDF + <usize>t * 4)
    );

    const decHash = hashU32Slice(DEC_DOCS_A, count);
    if (decHash != load<u64>(TERM_ORIG_HASH + <usize>t * 8)) {
      mismatches++;
    }
    h = (h ^ decHash) * 0x100000001b3;
    h = (h ^ score) * 0x100000001b3;
  }

  // 2. Run 32 two-term conjunctive queries decoding pairs into separate buffers
  for (let q: i32 = 0; q < 32; q++) {
    const tA = (q * 5) % NUM_TERMS;
    const tB = (q * 7 + 3) % NUM_TERMS;
    const cA = load<i32>(TERM_COUNT + <usize>tA * 4);
    const cB = load<i32>(TERM_COUNT + <usize>tB * 4);

    qmxDecodeSimd(
      DOC_SEL_SLAB + <usize>tA * 256,
      load<i32>(TERM_DOC_SELS + <usize>tA * 4),
      DOC_WORD_SLAB + <usize>tA * MAX_WORDS_PER_LIST * 16,
      DEC_DELTAS,
      cA
    );
    qmxDecodeSimd(
      TF_SEL_SLAB + <usize>tA * 256,
      load<i32>(TERM_TF_SELS + <usize>tA * 4),
      TF_WORD_SLAB + <usize>tA * MAX_WORDS_PER_LIST * 16,
      DEC_FREQS,
      cA
    );
    const sA = qmxReconstructAndScoreSimd(
      DEC_DELTAS,
      DEC_FREQS,
      DEC_DOCS_A,
      cA,
      load<i32>(TERM_IDF + <usize>tA * 4)
    );

    qmxDecodeSimd(
      DOC_SEL_SLAB + <usize>tB * 256,
      load<i32>(TERM_DOC_SELS + <usize>tB * 4),
      DOC_WORD_SLAB + <usize>tB * MAX_WORDS_PER_LIST * 16,
      DEC_DELTAS,
      cB
    );
    qmxDecodeSimd(
      TF_SEL_SLAB + <usize>tB * 256,
      load<i32>(TERM_TF_SELS + <usize>tB * 4),
      TF_WORD_SLAB + <usize>tB * MAX_WORDS_PER_LIST * 16,
      DEC_FREQS,
      cB
    );
    const sB = qmxReconstructAndScoreSimd(
      DEC_DELTAS,
      DEC_FREQS,
      DEC_DOCS_B,
      cB,
      load<i32>(TERM_IDF + <usize>tB * 4)
    );

    const inter = intersectSorted(DEC_DOCS_A, cA, DEC_DOCS_B, cB);
    h = (h ^ inter ^ sA ^ sB) * 0x100000001b3;
  }

  return h ^ (mismatches << 56);
}
