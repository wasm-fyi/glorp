// 128-Document Block-Max VByte Inverted Index + SIMD128 BM25 Block Scorer

export const NUM_DOCS: i32 = 16384;
export const BLOCK_SIZE: i32 = 128;
export const NUM_TERMS: i32 = 64;
export const MAX_TOTAL_POSTINGS: i32 = 131072;
export const MAX_BLOCKS: i32 = 4096;
export const MAX_VBYTE_BYTES: i32 = 262144;

export const BM25_K1: f32 = 1.2;
export const BM25_B: f32 = 0.75;

// Document lengths and normalized length factor: k1 * (1 - b + b * dl / avgdl)
export const DOC_NORM: usize = memory.data(NUM_DOCS * 4);

// Per-term index metadata
export const TERM_FIRST_BLOCK: usize = memory.data(NUM_TERMS * 4);
export const TERM_NUM_BLOCKS: usize = memory.data(NUM_TERMS * 4);
export const TERM_MAX_SCORE: usize = memory.data(NUM_TERMS * 4);
export const TERM_IDF: usize = memory.data(NUM_TERMS * 4);
export const TERM_DF: usize = memory.data(NUM_TERMS * 4);

// 128-doc Block Metadata
export const BLK_LAST_DOC: usize = memory.data(MAX_BLOCKS * 4);
export const BLK_MAX_SCORE: usize = memory.data(MAX_BLOCKS * 4);
export const BLK_DOC_OFF: usize = memory.data(MAX_BLOCKS * 4);
export const BLK_TF_OFF: usize = memory.data(MAX_BLOCKS * 4);
export const BLK_COUNT: usize = memory.data(MAX_BLOCKS * 2);

// VByte-compressed posting payloads
export const VBYTE_DOC_BUF: usize = memory.data(MAX_VBYTE_BYTES);
export const VBYTE_TF_BUF: usize = memory.data(MAX_VBYTE_BYTES);

// Temporary buffers used during index build
const TMP_DOC_IDS: usize = memory.data(NUM_DOCS * 4);
const TMP_TFS: usize = memory.data(NUM_DOCS * 4);
const TMP_SCORES: usize = memory.data(128 * 4);

export let totalBlocks: i32 = 0;

@inline
function writeVByte(buf: usize, offset: i32, val: u32): i32 {
  let v = val;
  let pos = offset;
  while (v >= 0x80) {
    store<u8>(buf + <usize>pos, <u8>((v & 0x7f) | 0x80));
    pos++;
    v >>= 7;
  }
  store<u8>(buf + <usize>pos, <u8>v);
  return pos + 1;
}

@inline
export function readVByte(buf: usize, ptrOut: usize): u32 {
  let pos = load<i32>(ptrOut);
  let res: u32 = 0;
  let shift: u32 = 0;
  while (true) {
    const b = <u32>load<u8>(buf + <usize>pos);
    pos++;
    res |= (b & 0x7f) << shift;
    if ((b & 0x80) == 0) break;
    shift += 7;
  }
  store<i32>(ptrOut, pos);
  return res;
}

// SIMD128 batch BM25 evaluation for a 128-doc block (4 postings per step)
export function scoreBlockSIMD(
  docIdsPtr: usize,
  tfsPtr: usize,
  count: i32,
  idf: f32,
  outScoresPtr: usize
): f32 {
  const vIdfK1Plus1 = f32x4.splat(idf * (BM25_K1 + 1.0));
  const vZero = f32x4.splat(0.0);
  let vMax = vZero;
  let i = 0;

  for (; i + 4 <= count; i += 4) {
    const d0 = load<i32>(docIdsPtr + <usize>(i * 4));
    const d1 = load<i32>(docIdsPtr + <usize>((i + 1) * 4));
    const d2 = load<i32>(docIdsPtr + <usize>((i + 2) * 4));
    const d3 = load<i32>(docIdsPtr + <usize>((i + 3) * 4));

    const vTf = f32x4.convert_i32x4_s(v128.load(tfsPtr + <usize>(i * 4)));
    let vNorm = f32x4.splat(load<f32>(DOC_NORM + <usize>(d0 * 4)));
    vNorm = f32x4.replace_lane(vNorm, 1, load<f32>(DOC_NORM + <usize>(d1 * 4)));
    vNorm = f32x4.replace_lane(vNorm, 2, load<f32>(DOC_NORM + <usize>(d2 * 4)));
    vNorm = f32x4.replace_lane(vNorm, 3, load<f32>(DOC_NORM + <usize>(d3 * 4)));

    const num = f32x4.mul(vTf, vIdfK1Plus1);
    const den = f32x4.add(vTf, vNorm);
    const scores = f32x4.div(num, den);
    v128.store(outScoresPtr + <usize>(i * 4), scores);
    vMax = f32x4.max(vMax, scores);
  }

  let maxScore = f32x4.extract_lane(vMax, 0);
  const m1 = f32x4.extract_lane(vMax, 1);
  const m2 = f32x4.extract_lane(vMax, 2);
  const m3 = f32x4.extract_lane(vMax, 3);
  if (m1 > maxScore) maxScore = m1;
  if (m2 > maxScore) maxScore = m2;
  if (m3 > maxScore) maxScore = m3;

  for (; i < count; i++) {
    const docId = load<i32>(docIdsPtr + <usize>(i * 4));
    const tf = <f32>load<i32>(tfsPtr + <usize>(i * 4));
    const norm = load<f32>(DOC_NORM + <usize>(docId * 4));
    const s = (idf * tf * (BM25_K1 + 1.0)) / (tf + norm);
    store<f32>(outScoresPtr + <usize>(i * 4), s);
    if (s > maxScore) maxScore = s;
  }

  return maxScore;
}

export function buildInvertedIndex(): void {
  // 1. Synthesize deterministic document lengths and compute BM25 length norm
  let rng: u32 = 0x12345678;
  let totalLen: u64 = 0;
  for (let d = 0; d < NUM_DOCS; d++) {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    const dl = 60 + <i32>(rng % 220);
    store<f32>(DOC_NORM + <usize>(d * 4), <f32>dl);
    totalLen += <u64>dl;
  }
  const avgDl: f32 = <f32>totalLen / <f32>NUM_DOCS;
  for (let d = 0; d < NUM_DOCS; d++) {
    const dl = load<f32>(DOC_NORM + <usize>(d * 4));
    const norm = BM25_K1 * ((1.0 - BM25_B) + BM25_B * (dl / avgDl));
    store<f32>(DOC_NORM + <usize>(d * 4), norm);
  }

  // 2. Build Zipfian inverted lists compressed into 128-doc VByte blocks
  totalBlocks = 0;
  let docByteCursor = 0;
  let tfByteCursor = 0;

  for (let t = 0; t < NUM_TERMS; t++) {
    // Zipfian posting density: term 0 is dense (~4000 docs), term 63 is rare (~120 docs)
    const strideBase = 3 + ((t * t) >> 4);
    let df = 0;
    let doc = (t * 7) % strideBase;
    while (doc < NUM_DOCS) {
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;

      // Occasional topical burst of postings inside a 128-doc window (realistic clustering)
      const inBurst = ((doc >> 7) + t) % 13 == 0;
      const tf = inBurst ? 3 + <i32>(rng & 7) : 1 + <i32>(rng & 1);
      store<i32>(TMP_DOC_IDS + <usize>(df * 4), doc);
      store<i32>(TMP_TFS + <usize>(df * 4), tf);
      df++;

      const step = inBurst ? 1 + <i32>(rng % 4) : 1 + <i32>(rng % <u32>strideBase);
      doc += step;
    }

    const idf = Mathf.log((<f32>NUM_DOCS - <f32>df + 0.5) / (<f32>df + 0.5) + 1.0);
    store<f32>(TERM_IDF + <usize>(t * 4), idf);
    store<i32>(TERM_DF + <usize>(t * 4), df);
    store<i32>(TERM_FIRST_BLOCK + <usize>(t * 4), totalBlocks);

    let termMax: f32 = 0.0;
    let numBlocks = 0;

    for (let start = 0; start < df; start += BLOCK_SIZE) {
      const cnt = start + BLOCK_SIZE <= df ? BLOCK_SIZE : df - start;
      const blkId = totalBlocks++;
      numBlocks++;

      const blockMax = scoreBlockSIMD(
        TMP_DOC_IDS + <usize>(start * 4),
        TMP_TFS + <usize>(start * 4),
        cnt,
        idf,
        TMP_SCORES
      );
      if (blockMax > termMax) termMax = blockMax;

      store<i32>(BLK_LAST_DOC + <usize>(blkId * 4), load<i32>(TMP_DOC_IDS + <usize>((start + cnt - 1) * 4)));
      store<f32>(BLK_MAX_SCORE + <usize>(blkId * 4), blockMax);
      store<i32>(BLK_DOC_OFF + <usize>(blkId * 4), docByteCursor);
      store<i32>(BLK_TF_OFF + <usize>(blkId * 4), tfByteCursor);
      store<u16>(BLK_COUNT + <usize>(blkId * 2), <u16>cnt);

      let prevDoc = 0;
      for (let i = 0; i < cnt; i++) {
        const d = load<i32>(TMP_DOC_IDS + <usize>((start + i) * 4));
        const delta = d - prevDoc;
        prevDoc = d;
        docByteCursor = writeVByte(VBYTE_DOC_BUF, docByteCursor, <u32>delta);
        tfByteCursor = writeVByte(VBYTE_TF_BUF, tfByteCursor, <u32>load<i32>(TMP_TFS + <usize>((start + i) * 4)));
      }
    }

    store<i32>(TERM_NUM_BLOCKS + <usize>(t * 4), numBlocks);
    store<f32>(TERM_MAX_SCORE + <usize>(t * 4), termMax);
  }
}
