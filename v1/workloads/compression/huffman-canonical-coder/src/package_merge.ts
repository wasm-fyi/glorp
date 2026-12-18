// Package-Merge length-limited Huffman bit-length solver & min-heap frequency tree.
// All data structures reside in fixed static memory buffers (zero heap allocation).

export const NUM_SYMS: i32 = 256;
export const MAX_BITS: i32 = 15;

// Symbol histogram and output bit-lengths
export const FREQ_PTR: usize = memory.data(256 * 4);       // u32[256]
export const LEN_LIMITED_PTR: usize = memory.data(256);   // u8[256]
export const LEN_UNCONSTR_PTR: usize = memory.data(256);  // u8[256]

// Active sorted symbols (up to 256)
const ACT_SYM_PTR: usize = memory.data(256 * 2);          // u16[256]
const ACT_FREQ_PTR: usize = memory.data(256 * 4);         // u32[256]

// Min-heap frequency tree (up to 511 nodes for 256 symbols)
const HEAP_PTR: usize = memory.data(512 * 2);             // i16[512]
const TREE_FREQ_PTR: usize = memory.data(512 * 4);        // u32[512]
const TREE_LEFT_PTR: usize = memory.data(512 * 2);        // i16[512]
const TREE_RIGHT_PTR: usize = memory.data(512 * 2);       // i16[512]
const TREE_DEPTH_PTR: usize = memory.data(512);           // u8[512]
const DFS_STACK_PTR: usize = memory.data(512 * 2);        // i16[512]

// Package-Merge node pool (max ~15 * 512 = 7680 nodes, allocate 8192)
const PM_WEIGHT_PTR: usize = memory.data(8192 * 4);       // u32[8192]
const PM_LEFT_PTR: usize = memory.data(8192 * 2);         // i16[8192] (-1 if leaf)
const PM_RIGHT_PTR: usize = memory.data(8192 * 2);        // i16[8192] (sym if leaf)

// Current level lists for Package-Merge (max 512 entries each)
const PM_SINGLE_PTR: usize = memory.data(256 * 2);        // i16[256] leaf node IDs
const PM_PREV_PTR: usize = memory.data(512 * 2);          // i16[512] prev packaged node IDs
const PM_CUR_PTR: usize = memory.data(512 * 2);           // i16[512] merged sorted node IDs
const PM_NEXT_PTR: usize = memory.data(512 * 2);          // i16[512] newly packaged node IDs
const PM_TRACE_STACK: usize = memory.data(8192 * 2);      // i16[8192] iterative traversal stack

@inline
function getFreq(s: i32): u32 {
  return load<u32>(FREQ_PTR + <usize>(s << 2));
}

@inline
function getTreeFreq(id: i32): u32 {
  return load<u32>(TREE_FREQ_PTR + <usize>(id << 2));
}

@inline
function getPmWeight(id: i32): u32 {
  return load<u32>(PM_WEIGHT_PTR + <usize>(id << 2));
}

export function computeHistogram(inPtr: usize, len: i32): void {
  for (let i: i32 = 0; i < NUM_SYMS; i++) {
    store<u32>(FREQ_PTR + <usize>(i << 2), 0);
  }
  for (let i: i32 = 0; i < len; i++) {
    let s: i32 = <i32>load<u8>(inPtr + <usize>i);
    let off: usize = <usize>(s << 2);
    store<u32>(FREQ_PTR + off, load<u32>(FREQ_PTR + off) + 1);
  }
}

function heapSwap(a: i32, b: i32): void {
  let va = load<i16>(HEAP_PTR + <usize>(a << 1));
  let vb = load<i16>(HEAP_PTR + <usize>(b << 1));
  store<i16>(HEAP_PTR + <usize>(a << 1), vb);
  store<i16>(HEAP_PTR + <usize>(b << 1), va);
}

function heapPush(heapLen: i32, nodeId: i16): i32 {
  let idx: i32 = heapLen;
  store<i16>(HEAP_PTR + <usize>(idx << 1), nodeId);
  while (idx > 0) {
    let parent: i32 = (idx - 1) >> 1;
    let curId: i32 = <i32>load<i16>(HEAP_PTR + <usize>(idx << 1));
    let parId: i32 = <i32>load<i16>(HEAP_PTR + <usize>(parent << 1));
    let fc: u32 = getTreeFreq(curId);
    let fp: u32 = getTreeFreq(parId);
    if (fc < fp || (fc == fp && curId < parId)) {
      heapSwap(idx, parent);
      idx = parent;
    } else {
      break;
    }
  }
  return heapLen + 1;
}

function heapPop(heapLen: i32): i16 {
  let top: i16 = load<i16>(HEAP_PTR);
  let last: i32 = heapLen - 1;
  store<i16>(HEAP_PTR, load<i16>(HEAP_PTR + <usize>(last << 1)));
  let idx: i32 = 0;
  while (true) {
    let left: i32 = (idx << 1) + 1;
    if (left >= last) break;
    let right: i32 = left + 1;
    let best: i32 = left;
    if (right < last) {
      let lid: i32 = <i32>load<i16>(HEAP_PTR + <usize>(left << 1));
      let rid: i32 = <i32>load<i16>(HEAP_PTR + <usize>(right << 1));
      let fl: u32 = getTreeFreq(lid);
      let fr: u32 = getTreeFreq(rid);
      if (fr < fl || (fr == fl && rid < lid)) {
        best = right;
      }
    }
    let idxId: i32 = <i32>load<i16>(HEAP_PTR + <usize>(idx << 1));
    let bestId: i32 = <i32>load<i16>(HEAP_PTR + <usize>(best << 1));
    let fi: u32 = getTreeFreq(idxId);
    let fb: u32 = getTreeFreq(bestId);
    if (fb < fi || (fb == fi && bestId < idxId)) {
      heapSwap(idx, best);
      idx = best;
    } else {
      break;
    }
  }
  return top;
}

// Builds unconstrained Huffman frequency tree using a binary min-heap and
// records exact unconstrained code lengths (can exceed 15 on skewed corpora).
// Returns maximum unconstrained bit length.
export function solveUnconstrainedMinHeap(): i32 {
  for (let i: i32 = 0; i < NUM_SYMS; i++) {
    store<u8>(LEN_UNCONSTR_PTR + <usize>i, 0);
  }
  let heapLen: i32 = 0;
  let numNodes: i32 = 0;
  for (let s: i32 = 0; s < NUM_SYMS; s++) {
    let f: u32 = getFreq(s);
    if (f > 0) {
      let id: i32 = numNodes++;
      store<u32>(TREE_FREQ_PTR + <usize>(id << 2), f);
      store<i16>(TREE_LEFT_PTR + <usize>(id << 1), -1);
      store<i16>(TREE_RIGHT_PTR + <usize>(id << 1), <i16>s);
      heapLen = heapPush(heapLen, <i16>id);
    }
  }
  if (heapLen == 0) return 0;
  if (heapLen == 1) {
    let onlyId: i32 = <i32>load<i16>(HEAP_PTR);
    let sym: i32 = <i32>load<i16>(TREE_RIGHT_PTR + <usize>(onlyId << 1));
    store<u8>(LEN_UNCONSTR_PTR + <usize>sym, 1);
    return 1;
  }

  while (heapLen > 1) {
    let a: i16 = heapPop(heapLen);
    heapLen--;
    let b: i16 = heapPop(heapLen);
    heapLen--;
    let pid: i32 = numNodes++;
    let fa: u32 = getTreeFreq(<i32>a);
    let fb: u32 = getTreeFreq(<i32>b);
    store<u32>(TREE_FREQ_PTR + <usize>(pid << 2), fa + fb);
    store<i16>(TREE_LEFT_PTR + <usize>(pid << 1), a);
    store<i16>(TREE_RIGHT_PTR + <usize>(pid << 1), b);
    heapLen = heapPush(heapLen, <i16>pid);
  }

  let root: i16 = heapPop(heapLen);
  let sp: i32 = 0;
  store<i16>(DFS_STACK_PTR, root);
  store<u8>(TREE_DEPTH_PTR + <usize>root, 0);
  sp = 1;
  let maxDepth: i32 = 0;

  while (sp > 0) {
    sp--;
    let cur: i32 = <i32>load<i16>(DFS_STACK_PTR + <usize>(sp << 1));
    let depth: u8 = load<u8>(TREE_DEPTH_PTR + <usize>cur);
    let l: i16 = load<i16>(TREE_LEFT_PTR + <usize>(cur << 1));
    let r: i16 = load<i16>(TREE_RIGHT_PTR + <usize>(cur << 1));
    if (l < 0) {
      store<u8>(LEN_UNCONSTR_PTR + <usize>r, depth);
      if (<i32>depth > maxDepth) maxDepth = <i32>depth;
    } else {
      store<u8>(TREE_DEPTH_PTR + <usize>l, depth + 1);
      store<u8>(TREE_DEPTH_PTR + <usize>r, depth + 1);
      store<i16>(DFS_STACK_PTR + <usize>(sp << 1), l);
      sp++;
      store<i16>(DFS_STACK_PTR + <usize>(sp << 1), r);
      sp++;
    }
  }
  return maxDepth;
}

// Package-Merge length-limited Huffman coding (enforces bit length <= MAX_BITS = 15).
// Returns number of active symbols.
export function solvePackageMerge(maxBits: i32): i32 {
  for (let i: i32 = 0; i < NUM_SYMS; i++) {
    store<u8>(LEN_LIMITED_PTR + <usize>i, 0);
  }

  let k: i32 = 0;
  for (let s: i32 = 0; s < NUM_SYMS; s++) {
    let f: u32 = getFreq(s);
    if (f > 0) {
      store<u16>(ACT_SYM_PTR + <usize>(k << 1), <u16>s);
      store<u32>(ACT_FREQ_PTR + <usize>(k << 2), f);
      k++;
    }
  }

  if (k == 0) return 0;
  if (k == 1) {
    let sym: i32 = <i32>load<u16>(ACT_SYM_PTR);
    store<u8>(LEN_LIMITED_PTR + <usize>sym, 1);
    return 1;
  }

  // Sort active symbols by ascending (freq, sym) via insertion sort (k <= 256)
  for (let i: i32 = 1; i < k; i++) {
    let keySym: u16 = load<u16>(ACT_SYM_PTR + <usize>(i << 1));
    let keyFreq: u32 = load<u32>(ACT_FREQ_PTR + <usize>(i << 2));
    let j: i32 = i - 1;
    while (j >= 0) {
      let jf: u32 = load<u32>(ACT_FREQ_PTR + <usize>(j << 2));
      let js: u16 = load<u16>(ACT_SYM_PTR + <usize>(j << 1));
      if (jf > keyFreq || (jf == keyFreq && js > keySym)) {
        store<u16>(ACT_SYM_PTR + <usize>((j + 1) << 1), js);
        store<u32>(ACT_FREQ_PTR + <usize>((j + 1) << 2), jf);
        j--;
      } else {
        break;
      }
    }
    store<u16>(ACT_SYM_PTR + <usize>((j + 1) << 1), keySym);
    store<u32>(ACT_FREQ_PTR + <usize>((j + 1) << 2), keyFreq);
  }

  let poolCount: i32 = 0;
  // Pre-create singleton leaf descriptors (reused across levels? Better: create per level
  // or reuse singletons! Reusing singleton leaf node IDs 0..k-1 across all levels saves pool!)
  for (let i: i32 = 0; i < k; i++) {
    let id: i32 = poolCount++;
    store<u32>(PM_WEIGHT_PTR + <usize>(id << 2), load<u32>(ACT_FREQ_PTR + <usize>(i << 2)));
    store<i16>(PM_LEFT_PTR + <usize>(id << 1), -1);
    store<i16>(PM_RIGHT_PTR + <usize>(id << 1), <i16>load<u16>(ACT_SYM_PTR + <usize>(i << 1)));
    store<i16>(PM_SINGLE_PTR + <usize>(i << 1), <i16>id);
  }

  let prevCount: i32 = 0;
  let curCount: i32 = 0;

  for (let level: i32 = 1; level <= maxBits; level++) {
    // Merge sorted singletons [0..k) and prevPkg [0..prevCount) into curList
    let iS: i32 = 0;
    let iP: i32 = 0;
    curCount = 0;
    while (iS < k && iP < prevCount) {
      let sid: i16 = load<i16>(PM_SINGLE_PTR + <usize>(iS << 1));
      let pid: i16 = load<i16>(PM_PREV_PTR + <usize>(iP << 1));
      let ws: u32 = getPmWeight(<i32>sid);
      let wp: u32 = getPmWeight(<i32>pid);
      if (ws <= wp) {
        store<i16>(PM_CUR_PTR + <usize>(curCount << 1), sid);
        iS++;
      } else {
        store<i16>(PM_CUR_PTR + <usize>(curCount << 1), pid);
        iP++;
      }
      curCount++;
    }
    while (iS < k) {
      store<i16>(PM_CUR_PTR + <usize>(curCount << 1), load<i16>(PM_SINGLE_PTR + <usize>(iS << 1)));
      iS++;
      curCount++;
    }
    while (iP < prevCount) {
      store<i16>(PM_CUR_PTR + <usize>(curCount << 1), load<i16>(PM_PREV_PTR + <usize>(iP << 1)));
      iP++;
      curCount++;
    }

    if (level < maxBits) {
      let nextCount: i32 = 0;
      let pairLimit: i32 = curCount & ~1;
      for (let p: i32 = 0; p < pairLimit; p += 2) {
        let l: i16 = load<i16>(PM_CUR_PTR + <usize>(p << 1));
        let r: i16 = load<i16>(PM_CUR_PTR + <usize>((p + 1) << 1));
        let nid: i32 = poolCount++;
        let w: u32 = getPmWeight(<i32>l) + getPmWeight(<i32>r);
        store<u32>(PM_WEIGHT_PTR + <usize>(nid << 2), w);
        store<i16>(PM_LEFT_PTR + <usize>(nid << 1), l);
        store<i16>(PM_RIGHT_PTR + <usize>(nid << 1), r);
        store<i16>(PM_NEXT_PTR + <usize>(nextCount << 1), <i16>nid);
        nextCount++;
      }
      for (let p: i32 = 0; p < nextCount; p++) {
        store<i16>(PM_PREV_PTR + <usize>(p << 1), load<i16>(PM_NEXT_PTR + <usize>(p << 1)));
      }
      prevCount = nextCount;
    }
  }

  // Trace first 2*(k-1) items from the final level
  let take: i32 = 2 * (k - 1);
  if (take > curCount) take = curCount;

  let sp: i32 = 0;
  for (let i: i32 = 0; i < take; i++) {
    store<i16>(PM_TRACE_STACK + <usize>(sp << 1), load<i16>(PM_CUR_PTR + <usize>(i << 1)));
    sp++;
  }
  while (sp > 0) {
    sp--;
    let id: i32 = <i32>load<i16>(PM_TRACE_STACK + <usize>(sp << 1));
    let l: i16 = load<i16>(PM_LEFT_PTR + <usize>(id << 1));
    let r: i16 = load<i16>(PM_RIGHT_PTR + <usize>(id << 1));
    if (l < 0) {
      let sym: usize = <usize>r;
      store<u8>(LEN_LIMITED_PTR + sym, load<u8>(LEN_LIMITED_PTR + sym) + 1);
    } else {
      store<i16>(PM_TRACE_STACK + <usize>(sp << 1), l);
      sp++;
      store<i16>(PM_TRACE_STACK + <usize>(sp << 1), r);
      sp++;
    }
  }
  return k;
}

// Verifies Kraft inequality at precision MAX_BITS: sum(2^(MAX_BITS - len)) == 2^MAX_BITS
export function verifyKraftSum(lenPtr: usize, numActive: i32): u32 {
  if (numActive == 0) return 0;
  if (numActive == 1) return 1 << (MAX_BITS - 1);
  let sum: u32 = 0;
  for (let s: i32 = 0; s < NUM_SYMS; s++) {
    let l: i32 = <i32>load<u8>(lenPtr + <usize>s);
    if (l > 0) {
      sum += <u32>1 << (MAX_BITS - l);
    }
  }
  return sum;
}
