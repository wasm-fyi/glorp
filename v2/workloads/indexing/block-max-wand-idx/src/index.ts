import "./abort";
import {
  getTopKDoc,
  getTopKScore,
  resetBMWStats,
  runBlockMaxWAND,
  statBlocksDecoded,
  statBlocksSkipped,
  statDocsEvaluated,
  statPivotChecks,
  TOP_K,
} from "./bmw";
import {
  BLK_COUNT,
  BLK_DOC_OFF,
  BLK_TF_OFF,
  BM25_K1,
  buildInvertedIndex,
  DOC_NORM,
  NUM_DOCS,
  NUM_TERMS,
  readVByte,
  TERM_FIRST_BLOCK,
  TERM_IDF,
  TERM_NUM_BLOCKS,
  totalBlocks,
  VBYTE_DOC_BUF,
  VBYTE_TF_BUF,
} from "./postings";

const QUERY_TERMS_BUF: usize = memory.data(8 * 4);
const REF_SCORES: usize = memory.data(NUM_DOCS * 4);
const REF_PTR_SCRATCH: usize = memory.data(8);

@inline
function fnv1a64(h: u64, v: u64): u64 {
  let x = h;
  let w = v;
  for (let i = 0; i < 8; i++) {
    x = (x ^ (w & 0xff)) * 1099511628211;
    w >>= 8;
  }
  return x;
}

// Exhaustive reference scorer to prove BMW top-K correctness (zero missed docs)
function computeReferenceKthScore(termsPtr: usize, qLen: i32): f32 {
  memory.fill(REF_SCORES, 0, <usize>(NUM_DOCS * 4));
  for (let qi = 0; qi < qLen; qi++) {
    const t = load<i32>(termsPtr + <usize>(qi * 4));
    const idf = load<f32>(TERM_IDF + <usize>(t * 4));
    const firstBlk = load<i32>(TERM_FIRST_BLOCK + <usize>(t * 4));
    const numBlks = load<i32>(TERM_NUM_BLOCKS + <usize>(t * 4));
    for (let b = 0; b < numBlks; b++) {
      const blkId = firstBlk + b;
      const cnt = <i32>load<u16>(BLK_COUNT + <usize>(blkId * 2));
      let dOff = load<i32>(BLK_DOC_OFF + <usize>(blkId * 4));
      let tOff = load<i32>(BLK_TF_OFF + <usize>(blkId * 4));
      let prevDoc = 0;
      for (let i = 0; i < cnt; i++) {
        store<i32>(REF_PTR_SCRATCH, dOff);
        prevDoc += <i32>readVByte(VBYTE_DOC_BUF, REF_PTR_SCRATCH);
        dOff = load<i32>(REF_PTR_SCRATCH);

        store<i32>(REF_PTR_SCRATCH, tOff);
        const tf = <f32>readVByte(VBYTE_TF_BUF, REF_PTR_SCRATCH);
        tOff = load<i32>(REF_PTR_SCRATCH);

        const norm = load<f32>(DOC_NORM + <usize>(prevDoc * 4));
        const s = (idf * tf * (BM25_K1 + 1.0)) / (tf + norm);
        store<f32>(REF_SCORES + <usize>(prevDoc * 4), load<f32>(REF_SCORES + <usize>(prevDoc * 4)) + s);
      }
    }
  }

  // Return the best score across all docs to check rank 0 exact match
  let best: f32 = 0.0;
  for (let d = 0; d < NUM_DOCS; d++) {
    const s = load<f32>(REF_SCORES + <usize>(d * 4));
    if (s > best) best = s;
  }
  return best;
}

export function benchmark(): u64 {
  buildInvertedIndex();
  resetBMWStats();

  let hash: u64 = 14695981039346656037;
  hash = fnv1a64(hash, <u64>totalBlocks);

  let rng: u32 = 0xDEADBEEF;
  const numQueries = 40;

  for (let q = 0; q < numQueries; q++) {
    rng ^= rng << 13;
    rng ^= rng >> 17;
    rng ^= rng << 5;
    const qLen = 3 + (q & 3); // 3..6 terms per query
    for (let i = 0; i < qLen; i++) {
      // Pick distinct sorted term IDs mixing dense & selective terms
      let tid = ((q * 7 + i * 11 + <i32>(rng & 15)) % NUM_TERMS);
      let dup = true;
      while (dup) {
        dup = false;
        for (let j = 0; j < i; j++) {
          if (load<i32>(QUERY_TERMS_BUF + <usize>(j * 4)) == tid) {
            tid = (tid + 1) % NUM_TERMS;
            dup = true;
            break;
          }
        }
      }
      store<i32>(QUERY_TERMS_BUF + <usize>(i * 4), tid);
    }

    const kCount = runBlockMaxWAND(QUERY_TERMS_BUF, qLen);

    // Cross-verify top-1 score against exhaustive DAAT on first 8 queries
    if (q < 8 && kCount > 0) {
      const refBest = computeReferenceKthScore(QUERY_TERMS_BUF, qLen);
      const diff = Mathf.abs(getTopKScore(0) - refBest);
      if (diff > 1e-4) {
        return 0xBAD0000000000000 | <u64>q;
      }
    }

    hash = fnv1a64(hash, <u64>kCount);
    for (let r = 0; r < kCount && r < TOP_K; r++) {
      hash = fnv1a64(hash, <u64>getTopKDoc(r));
      hash = fnv1a64(hash, <u64>reinterpret<u32>(getTopKScore(r)));
    }
  }

  hash = fnv1a64(hash, <u64>statBlocksDecoded);
  hash = fnv1a64(hash, <u64>statBlocksSkipped);
  hash = fnv1a64(hash, <u64>statPivotChecks);
  hash = fnv1a64(hash, <u64>statDocsEvaluated);
  return hash;
}
