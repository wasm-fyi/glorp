import {
  BLK_COUNT,
  BLK_DOC_OFF,
  BLK_LAST_DOC,
  BLK_MAX_SCORE,
  BLK_TF_OFF,
  BM25_K1,
  DOC_NORM,
  NUM_DOCS,
  readVByte,
  scoreBlockSIMD,
  TERM_FIRST_BLOCK,
  TERM_IDF,
  TERM_MAX_SCORE,
  TERM_NUM_BLOCKS,
  VBYTE_DOC_BUF,
  VBYTE_TF_BUF,
} from "./postings";

export const MAX_QUERY_TERMS: i32 = 8;
export const TOP_K: i32 = 10;
const INF_DOC: i32 = NUM_DOCS + 1;

// Per-cursor decompressed 128-doc block cache
const CUR_TERM_ID: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_IDF: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_MAX_SCORE: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_FIRST_BLK: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_END_BLK: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_BLK: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_SHALLOW_BLK: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_DECODED_BLK: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_POS_IN_BLK: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_BLK_LEN: usize = memory.data(MAX_QUERY_TERMS * 4);
const CUR_DOC_ID: usize = memory.data(MAX_QUERY_TERMS * 4);

const CUR_BLOCK_DOCS: usize = memory.data(MAX_QUERY_TERMS * 128 * 4);
const CUR_BLOCK_TFS: usize = memory.data(MAX_QUERY_TERMS * 128 * 4);
const CUR_BLOCK_SCORES: usize = memory.data(MAX_QUERY_TERMS * 128 * 4);
const CURSOR_ORDER: usize = memory.data(MAX_QUERY_TERMS * 4);

// Scratch pointer for readVByte
const VBYTE_PTR_SCRATCH: usize = memory.data(8);

// Top-K min-heap
const HEAP_SCORE: usize = memory.data(TOP_K * 4);
const HEAP_DOC: usize = memory.data(TOP_K * 4);
let heapSize: i32 = 0;

// Telemetry counters
export let statBlocksDecoded: i32 = 0;
export let statBlocksSkipped: i32 = 0;
export let statPivotChecks: i32 = 0;
export let statDocsEvaluated: i32 = 0;

export function resetBMWStats(): void {
  statBlocksDecoded = 0;
  statBlocksSkipped = 0;
  statPivotChecks = 0;
  statDocsEvaluated = 0;
}

@inline
function getCurDoc(c: i32): i32 {
  return load<i32>(CUR_DOC_ID + <usize>(c * 4));
}

function decodeBlockForCursor(c: i32, blkId: i32): void {
  if (load<i32>(CUR_DECODED_BLK + <usize>(c * 4)) == blkId) return;
  statBlocksDecoded++;

  const cnt = <i32>load<u16>(BLK_COUNT + <usize>(blkId * 2));
  const docsOut = CUR_BLOCK_DOCS + <usize>(c * 128 * 4);
  const tfsOut = CUR_BLOCK_TFS + <usize>(c * 128 * 4);
  const scoresOut = CUR_BLOCK_SCORES + <usize>(c * 128 * 4);

  store<i32>(VBYTE_PTR_SCRATCH, load<i32>(BLK_DOC_OFF + <usize>(blkId * 4)));
  let prevDoc = 0;
  for (let i = 0; i < cnt; i++) {
    prevDoc += <i32>readVByte(VBYTE_DOC_BUF, VBYTE_PTR_SCRATCH);
    store<i32>(docsOut + <usize>(i * 4), prevDoc);
  }

  store<i32>(VBYTE_PTR_SCRATCH, load<i32>(BLK_TF_OFF + <usize>(blkId * 4)));
  for (let i = 0; i < cnt; i++) {
    store<i32>(tfsOut + <usize>(i * 4), <i32>readVByte(VBYTE_TF_BUF, VBYTE_PTR_SCRATCH));
  }

  const idf = load<f32>(CUR_IDF + <usize>(c * 4));
  scoreBlockSIMD(docsOut, tfsOut, cnt, idf, scoresOut);

  store<i32>(CUR_DECODED_BLK + <usize>(c * 4), blkId);
  store<i32>(CUR_BLK_LEN + <usize>(c * 4), cnt);
}

function cursorMoveTo(c: i32, targetDoc: i32): void {
  let blk = load<i32>(CUR_BLK + <usize>(c * 4));
  const endBlk = load<i32>(CUR_END_BLK + <usize>(c * 4));
  if (blk >= endBlk) {
    store<i32>(CUR_DOC_ID + <usize>(c * 4), INF_DOC);
    return;
  }

  const startBlk = blk;
  while (blk < endBlk && load<i32>(BLK_LAST_DOC + <usize>(blk * 4)) < targetDoc) {
    blk++;
  }
  if (blk > startBlk) {
    const skipped = blk - startBlk - (load<i32>(CUR_DECODED_BLK + <usize>(c * 4)) == startBlk ? 1 : 0);
    if (skipped > 0) statBlocksSkipped += skipped;
  }
  store<i32>(CUR_BLK + <usize>(c * 4), blk);
  if (blk >= endBlk) {
    store<i32>(CUR_DOC_ID + <usize>(c * 4), INF_DOC);
    return;
  }

  let pos = load<i32>(CUR_DECODED_BLK + <usize>(c * 4)) == blk ? load<i32>(CUR_POS_IN_BLK + <usize>(c * 4)) : 0;
  decodeBlockForCursor(c, blk);
  const cnt = load<i32>(CUR_BLK_LEN + <usize>(c * 4));
  const docsBase = CUR_BLOCK_DOCS + <usize>(c * 128 * 4);

  // Gallop / binary search within the 128-doc block
  let lo = pos;
  let hi = cnt - 1;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (load<i32>(docsBase + <usize>(mid * 4)) < targetDoc) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }

  store<i32>(CUR_POS_IN_BLK + <usize>(c * 4), lo);
  store<i32>(CUR_DOC_ID + <usize>(c * 4), load<i32>(docsBase + <usize>(lo * 4)));
}

function cursorShallowMoveTo(c: i32, targetDoc: i32): f32 {
  let blk = load<i32>(CUR_SHALLOW_BLK + <usize>(c * 4));
  const curBlk = load<i32>(CUR_BLK + <usize>(c * 4));
  if (blk < curBlk) blk = curBlk;
  const endBlk = load<i32>(CUR_END_BLK + <usize>(c * 4));

  while (blk < endBlk && load<i32>(BLK_LAST_DOC + <usize>(blk * 4)) < targetDoc) {
    blk++;
  }
  store<i32>(CUR_SHALLOW_BLK + <usize>(c * 4), blk);
  if (blk >= endBlk) return 0.0;
  return load<f32>(BLK_MAX_SCORE + <usize>(blk * 4));
}

function cursorShallowNextDoc(c: i32): i32 {
  const blk = load<i32>(CUR_SHALLOW_BLK + <usize>(c * 4));
  const endBlk = load<i32>(CUR_END_BLK + <usize>(c * 4));
  if (blk >= endBlk) return INF_DOC;
  return load<i32>(BLK_LAST_DOC + <usize>(blk * 4)) + 1;
}

@inline
function heapThreshold(): f32 {
  return heapSize < TOP_K ? 0.0 : load<f32>(HEAP_SCORE);
}

function heapInsert(score: f32, docId: i32): void {
  if (heapSize < TOP_K) {
    let idx = heapSize++;
    while (idx > 0) {
      const parent = (idx - 1) >> 1;
      const ps = load<f32>(HEAP_SCORE + <usize>(parent * 4));
      const pd = load<i32>(HEAP_DOC + <usize>(parent * 4));
      if (ps < score || (ps == score && pd > docId)) break;
      store<f32>(HEAP_SCORE + <usize>(idx * 4), ps);
      store<i32>(HEAP_DOC + <usize>(idx * 4), pd);
      idx = parent;
    }
    store<f32>(HEAP_SCORE + <usize>(idx * 4), score);
    store<i32>(HEAP_DOC + <usize>(idx * 4), docId);
  } else {
    const minS = load<f32>(HEAP_SCORE);
    const minD = load<i32>(HEAP_DOC);
    if (score < minS || (score == minS && docId >= minD)) return;
    let idx = 0;
    while (true) {
      const l = (idx << 1) + 1;
      const r = l + 1;
      let smallest = idx;
      let smS = score;
      let smD = docId;
      if (l < heapSize) {
        const ls = load<f32>(HEAP_SCORE + <usize>(l * 4));
        const ld = load<i32>(HEAP_DOC + <usize>(l * 4));
        if (ls < smS || (ls == smS && ld > smD)) {
          smallest = l;
          smS = ls;
          smD = ld;
        }
      }
      if (r < heapSize) {
        const rs = load<f32>(HEAP_SCORE + <usize>(r * 4));
        const rd = load<i32>(HEAP_DOC + <usize>(r * 4));
        if (rs < smS || (rs == smS && rd > smD)) {
          smallest = r;
          smS = rs;
          smD = rd;
        }
      }
      if (smallest == idx) break;
      store<f32>(HEAP_SCORE + <usize>(idx * 4), smS);
      store<i32>(HEAP_DOC + <usize>(idx * 4), smD);
      idx = smallest;
    }
    store<f32>(HEAP_SCORE + <usize>(idx * 4), score);
    store<i32>(HEAP_DOC + <usize>(idx * 4), docId);
  }
}

function sortCursors(qLen: i32): void {
  for (let i = 1; i < qLen; i++) {
    const key = load<i32>(CURSOR_ORDER + <usize>(i * 4));
    const kd = getCurDoc(key);
    let j = i - 1;
    while (j >= 0) {
      const cj = load<i32>(CURSOR_ORDER + <usize>(j * 4));
      if (getCurDoc(cj) <= kd) break;
      store<i32>(CURSOR_ORDER + <usize>((j + 1) * 4), cj);
      j--;
    }
    store<i32>(CURSOR_ORDER + <usize>((j + 1) * 4), key);
  }
}

export function runBlockMaxWAND(termsPtr: usize, qLen: i32): i32 {
  heapSize = 0;

  for (let i = 0; i < qLen; i++) {
    const termId = load<i32>(termsPtr + <usize>(i * 4));
    const firstBlk = load<i32>(TERM_FIRST_BLOCK + <usize>(termId * 4));
    const numBlks = load<i32>(TERM_NUM_BLOCKS + <usize>(termId * 4));
    store<i32>(CUR_TERM_ID + <usize>(i * 4), termId);
    store<f32>(CUR_IDF + <usize>(i * 4), load<f32>(TERM_IDF + <usize>(termId * 4)));
    store<f32>(CUR_MAX_SCORE + <usize>(i * 4), load<f32>(TERM_MAX_SCORE + <usize>(termId * 4)));
    store<i32>(CUR_FIRST_BLK + <usize>(i * 4), firstBlk);
    store<i32>(CUR_END_BLK + <usize>(i * 4), firstBlk + numBlks);
    store<i32>(CUR_BLK + <usize>(i * 4), firstBlk);
    store<i32>(CUR_SHALLOW_BLK + <usize>(i * 4), firstBlk);
    store<i32>(CUR_DECODED_BLK + <usize>(i * 4), -1);
    store<i32>(CUR_POS_IN_BLK + <usize>(i * 4), 0);
    store<i32>(CURSOR_ORDER + <usize>(i * 4), i);
    cursorMoveTo(i, 0);
  }

  while (true) {
    sortCursors(qLen);
    const thresh = heapThreshold();

    // Find pivot term where cumulative termMaxScore > threshold
    let upperBound: f32 = 0.0;
    let pivotIdx = -1;
    for (let i = 0; i < qLen; i++) {
      const c = load<i32>(CURSOR_ORDER + <usize>(i * 4));
      if (getCurDoc(c) >= INF_DOC) break;
      upperBound += load<f32>(CUR_MAX_SCORE + <usize>(c * 4));
      if (upperBound > thresh) {
        pivotIdx = i;
        break;
      }
    }
    if (pivotIdx < 0) break;

    statPivotChecks++;
    const pivotCursor = load<i32>(CURSOR_ORDER + <usize>(pivotIdx * 4));
    const pivotDoc = getCurDoc(pivotCursor);

    // Include any tied cursors at pivotDoc
    while (pivotIdx + 1 < qLen) {
      const nextC = load<i32>(CURSOR_ORDER + <usize>((pivotIdx + 1) * 4));
      if (getCurDoc(nextC) == pivotDoc) {
        pivotIdx++;
      } else {
        break;
      }
    }

    // Shallow block-max upper bound check over cursors 0..pivotIdx
    let blockMaxSum: f32 = 0.0;
    for (let i = 0; i <= pivotIdx; i++) {
      const c = load<i32>(CURSOR_ORDER + <usize>(i * 4));
      blockMaxSum += cursorShallowMoveTo(c, pivotDoc);
    }

    if (blockMaxSum > thresh) {
      const c0 = load<i32>(CURSOR_ORDER);
      if (getCurDoc(c0) == pivotDoc) {
        // Evaluate exact BM25 score for pivotDoc across matching cursors
        statDocsEvaluated++;
        let score: f32 = 0.0;
        for (let i = 0; i <= pivotIdx; i++) {
          const c = load<i32>(CURSOR_ORDER + <usize>(i * 4));
          const pos = load<i32>(CUR_POS_IN_BLK + <usize>(c * 4));
          score += load<f32>(CUR_BLOCK_SCORES + <usize>((c * 128 + pos) * 4));
          // Advance cursor to next posting
          const nextPos = pos + 1;
          const cnt = load<i32>(CUR_BLK_LEN + <usize>(c * 4));
          if (nextPos < cnt) {
            store<i32>(CUR_POS_IN_BLK + <usize>(c * 4), nextPos);
            store<i32>(CUR_DOC_ID + <usize>(c * 4), load<i32>(CUR_BLOCK_DOCS + <usize>((c * 128 + nextPos) * 4)));
          } else {
            const nextBlk = load<i32>(CUR_BLK + <usize>(c * 4)) + 1;
            store<i32>(CUR_BLK + <usize>(c * 4), nextBlk);
            if (nextBlk >= load<i32>(CUR_END_BLK + <usize>(c * 4))) {
              store<i32>(CUR_DOC_ID + <usize>(c * 4), INF_DOC);
            } else {
              decodeBlockForCursor(c, nextBlk);
              store<i32>(CUR_POS_IN_BLK + <usize>(c * 4), 0);
              store<i32>(CUR_DOC_ID + <usize>(c * 4), load<i32>(CUR_BLOCK_DOCS + <usize>(c * 128 * 4)));
            }
          }
        }
        heapInsert(score, pivotDoc);
      } else {
        // Advance c0 directly to pivotDoc
        cursorMoveTo(c0, pivotDoc);
      }
    } else {
      // Block-Max Upper Bound Pruning! Skip past the minimum block boundary among 0..pivotIdx
      let minNext = INF_DOC;
      for (let i = 0; i <= pivotIdx; i++) {
        const c = load<i32>(CURSOR_ORDER + <usize>(i * 4));
        const nb = cursorShallowNextDoc(c);
        if (nb < minNext) minNext = nb;
      }
      if (pivotIdx + 1 < qLen) {
        const nextPivotDoc = getCurDoc(load<i32>(CURSOR_ORDER + <usize>((pivotIdx + 1) * 4)));
        if (nextPivotDoc < minNext) minNext = nextPivotDoc;
      }
      let nextTarget = pivotDoc + 1;
      if (minNext > nextTarget) nextTarget = minNext;

      // Advance c0 (earliest cursor) to nextTarget
      const c0 = load<i32>(CURSOR_ORDER);
      cursorMoveTo(c0, nextTarget);
    }
  }

  // Sort final top-K descending by score, ascending by docId
  for (let i = 0; i < heapSize; i++) {
    for (let j = i + 1; j < heapSize; j++) {
      const si = load<f32>(HEAP_SCORE + <usize>(i * 4));
      const di = load<i32>(HEAP_DOC + <usize>(i * 4));
      const sj = load<f32>(HEAP_SCORE + <usize>(j * 4));
      const dj = load<i32>(HEAP_DOC + <usize>(j * 4));
      if (sj > si || (sj == si && dj < di)) {
        store<f32>(HEAP_SCORE + <usize>(i * 4), sj);
        store<i32>(HEAP_DOC + <usize>(i * 4), dj);
        store<f32>(HEAP_SCORE + <usize>(j * 4), si);
        store<i32>(HEAP_DOC + <usize>(j * 4), di);
      }
    }
  }
  return heapSize;
}

export function getTopKDoc(rank: i32): i32 {
  return load<i32>(HEAP_DOC + <usize>(rank * 4));
}

export function getTopKScore(rank: i32): f32 {
  return load<f32>(HEAP_SCORE + <usize>(rank * 4));
}
