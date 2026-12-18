import {
  MAX_BLOCKS,
  OP_JMP,
  OP_PHI,
  OP_STORE,
  OP_BR_COND,
  numBlocks,
  addBlock,
  addEdge,
  redirectEdge,
  emitInst,
  getPredCnt,
  getPred,
  getSuccCnt,
  getSucc,
  getBlkInstCnt,
  getBlkInst,
  getOp,
  getTermInst,
  getImm,
  setImm,
  getPhiCnt,
  getPhiBlk,
  setPhiBlk,
} from "./ir";
import { dominates, computeDominators } from "./dom";

export const MAX_LOOPS: i32 = 32;

// Per-loop metadata: header(4), preheader(4), size(4), depth(4), hasStore(4), exitCnt(4), exits[8](32) = 56 bytes -> 64 aligned
const LOOP_STRIDE: i32 = 64;
const LOOP_PTR: usize = memory.data(MAX_LOOPS * LOOP_STRIDE);
// Membership bitset: 32 loops * 8 u32 words (256 blocks)
const LOOP_BITS_PTR: usize = memory.data(MAX_LOOPS * 32);
const BFS_Q_PTR: usize = memory.data(MAX_BLOCKS * 4);
const ORDER_PTR: usize = memory.data(MAX_LOOPS * 4);

export let numLoops: i32 = 0;

@inline function loopBase(l: i32): usize { return LOOP_PTR + <usize>(l * LOOP_STRIDE); }
@inline function bitsBase(l: i32): usize { return LOOP_BITS_PTR + <usize>(l * 32); }

export function getLoopHeader(l: i32): i32 { return load<i32>(loopBase(l) + 0); }
export function getLoopPreheader(l: i32): i32 { return load<i32>(loopBase(l) + 4); }
export function getLoopSize(l: i32): i32 { return load<i32>(loopBase(l) + 8); }
export function getLoopDepth(l: i32): i32 { return load<i32>(loopBase(l) + 12); }
export function getLoopHasStore(l: i32): bool { return load<i32>(loopBase(l) + 16) != 0; }
export function getLoopExitCnt(l: i32): i32 { return load<i32>(loopBase(l) + 20); }
export function getLoopExit(l: i32, idx: i32): i32 { return load<i32>(loopBase(l) + 24 + <usize>(idx << 2)); }

export function loopContains(l: i32, b: i32): bool {
  const w: i32 = b >> 5;
  const bit: u32 = <u32>1 << (b & 31);
  return (load<u32>(bitsBase(l) + <usize>(w << 2)) & bit) != 0;
}

function loopSetBlock(l: i32, b: i32): bool {
  const p: usize = bitsBase(l) + <usize>((b >> 5) << 2);
  const bit: u32 = <u32>1 << (b & 31);
  const old: u32 = load<u32>(p);
  if ((old & bit) != 0) return false;
  store<u32>(p, old | bit);
  return true;
}

function findOrCreateLoop(header: i32): i32 {
  for (let l: i32 = 0; l < numLoops; l++) {
    if (getLoopHeader(l) == header) return l;
  }
  if (numLoops >= MAX_LOOPS) return -1;
  const id: i32 = numLoops++;
  const lb: usize = loopBase(id);
  store<i32>(lb + 0, header);
  store<i32>(lb + 4, -1);
  store<i32>(lb + 8, 1);
  store<i32>(lb + 12, 1);
  store<i32>(lb + 16, 0);
  store<i32>(lb + 20, 0);
  for (let w: i32 = 0; w < 8; w++) {
    store<u32>(bitsBase(id) + <usize>(w << 2), 0);
  }
  loopSetBlock(id, header);
  return id;
}

export function detectLoopsAndInsertPreheaders(): void {
  numLoops = 0;
  const origBlocks: i32 = numBlocks;

  // 1. Discover backedges u -> h where h dominates u
  for (let u: i32 = 0; u < origBlocks; u++) {
    const sc: i32 = getSuccCnt(u);
    for (let si: i32 = 0; si < sc; si++) {
      const h: i32 = getSucc(u, si);
      if (dominates(h, u)) {
        const lid: i32 = findOrCreateLoop(h);
        if (lid < 0) continue;
        // Reverse BFS from backedge source u up to header h
        let qHead: i32 = 0;
        let qTail: i32 = 0;
        if (loopSetBlock(lid, u)) {
          store<i32>(BFS_Q_PTR + <usize>(qTail << 2), u);
          qTail++;
        }
        while (qHead < qTail) {
          const cur: i32 = load<i32>(BFS_Q_PTR + <usize>(qHead << 2));
          qHead++;
          if (cur == h) continue;
          const pc: i32 = getPredCnt(cur);
          for (let pi: i32 = 0; pi < pc; pi++) {
            const p: i32 = getPred(cur, pi);
            if (loopSetBlock(lid, p)) {
              store<i32>(BFS_Q_PTR + <usize>(qTail << 2), p);
              qTail++;
            }
          }
        }
      }
    }
  }

  // 2. Compute loop sizes, side-effect flags, and exit blocks
  for (let l: i32 = 0; l < numLoops; l++) {
    let sz: i32 = 0;
    let hasStore: i32 = 0;
    let exitCnt: i32 = 0;
    for (let b: i32 = 0; b < origBlocks; b++) {
      if (!loopContains(l, b)) continue;
      sz++;
      const ic: i32 = getBlkInstCnt(b);
      for (let ii: i32 = 0; ii < ic; ii++) {
        if (getOp(getBlkInst(b, ii)) == OP_STORE) {
          hasStore = 1;
        }
      }
      const sc: i32 = getSuccCnt(b);
      for (let si: i32 = 0; si < sc; si++) {
        const s: i32 = getSucc(b, si);
        if (!loopContains(l, s)) {
          // b is an exiting block (or s is exit target; track exiting block b for dominance checks)
          let dup: bool = false;
          for (let k: i32 = 0; k < exitCnt; k++) {
            if (getLoopExit(l, k) == b) { dup = true; break; }
          }
          if (!dup && exitCnt < 8) {
            store<i32>(loopBase(l) + 24 + <usize>(exitCnt << 2), b);
            exitCnt++;
          }
        }
      }
    }
    store<i32>(loopBase(l) + 8, sz);
    store<i32>(loopBase(l) + 16, hasStore);
    store<i32>(loopBase(l) + 20, exitCnt);
  }

  // 3. Compute loop nesting depths (loop l1 nested inside l2 iff l2 contains header(l1) and size(l2) > size(l1))
  for (let l1: i32 = 0; l1 < numLoops; l1++) {
    let depth: i32 = 1;
    const h1: i32 = getLoopHeader(l1);
    const sz1: i32 = getLoopSize(l1);
    for (let l2: i32 = 0; l2 < numLoops; l2++) {
      if (l1 != l2 && loopContains(l2, h1) && getLoopSize(l2) > sz1) {
        depth++;
      }
    }
    store<i32>(loopBase(l1) + 12, depth);
  }

  // 4. Insert explicit loop preheaders for every natural loop
  for (let l: i32 = 0; l < numLoops; l++) {
    const h: i32 = getLoopHeader(l);
    const ph: i32 = addBlock();
    if (ph < 0) break;
    store<i32>(loopBase(l) + 4, ph);

    // Collect outside predecessors of header h
    let outPreds: i32 = 0;
    const pc: i32 = getPredCnt(h);
    for (let pi: i32 = 0; pi < pc; pi++) {
      const p: i32 = getPred(h, pi);
      if (!loopContains(l, p)) {
        store<i32>(BFS_Q_PTR + <usize>(outPreds << 2), p);
        outPreds++;
      }
    }

    // Redirect outside edges p -> h to p -> ph
    for (let oi: i32 = 0; oi < outPreds; oi++) {
      const p: i32 = load<i32>(BFS_Q_PTR + <usize>(oi << 2));
      redirectEdge(p, h, ph);
      const term: i32 = getTermInst(p);
      if (term >= 0 && (getOp(term) == OP_JMP || getOp(term) == OP_BR_COND)) {
        if (getImm(term) == h) setImm(term, ph);
      }
    }

    // Remap phi incoming blocks from outside preds to ph
    const hic: i32 = getBlkInstCnt(h);
    for (let ii: i32 = 0; ii < hic; ii++) {
      const ins: i32 = getBlkInst(h, ii);
      if (getOp(ins) != OP_PHI) continue;
      const pcnt: i32 = getPhiCnt(ins);
      for (let k: i32 = 0; k < pcnt; k++) {
        const pb: i32 = getPhiBlk(ins, k);
        if (!loopContains(l, pb)) {
          setPhiBlk(ins, k, ph);
        }
      }
    }

    // Preheader unconditionally jumps to header
    emitInst(ph, OP_JMP, -1, -1, h, false);
    addEdge(ph, h);

    // Add preheader to any enclosing outer loop that contains header h
    for (let outer: i32 = 0; outer < numLoops; outer++) {
      if (outer != l && loopContains(outer, h) && getLoopSize(outer) > getLoopSize(l)) {
        loopSetBlock(outer, ph);
      }
    }
  }

  // Recompute dominators with newly inserted preheaders
  computeDominators();
}

export function sortLoopsInnermostFirst(): void {
  for (let i: i32 = 0; i < numLoops; i++) {
    store<i32>(ORDER_PTR + <usize>(i << 2), i);
  }
  for (let i: i32 = 1; i < numLoops; i++) {
    const key: i32 = load<i32>(ORDER_PTR + <usize>(i << 2));
    const kd: i32 = getLoopDepth(key);
    const ks: i32 = getLoopSize(key);
    let j: i32 = i - 1;
    while (j >= 0) {
      const cur: i32 = load<i32>(ORDER_PTR + <usize>(j << 2));
      const cd: i32 = getLoopDepth(cur);
      const cs: i32 = getLoopSize(cur);
      if (cd < kd || (cd == kd && cs > ks)) {
        store<i32>(ORDER_PTR + <usize>((j + 1) << 2), cur);
        j--;
      } else {
        break;
      }
    }
    store<i32>(ORDER_PTR + <usize>((j + 1) << 2), key);
  }
}

export function getSortedLoop(idx: i32): i32 {
  return load<i32>(ORDER_PTR + <usize>(idx << 2));
}
