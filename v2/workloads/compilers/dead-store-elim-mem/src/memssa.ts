import {
  MAX_BLKS,
  MAX_INSTS,
  MemOp,
  blkEnd,
  blkIdom,
  blkPostIdom,
  blkPredCount,
  blkPreds,
  blkStart,
  blkSucc0,
  blkSucc1,
  gNumBlks,
  gNumInsts,
  instDead,
  instOp,
} from "./cfg";

// MemorySSA construction: MemoryLiveOnEntry, MemoryDef, MemoryUse, MemoryPhi

export enum MemAccKind {
  LiveOnEntry = 0,
  Def = 1,
  Use = 2,
  Phi = 3,
}

export const MAX_MEM_ACCESSES: i32 = 256;
export const accKind = new StaticArray<u8>(MAX_MEM_ACCESSES);
export const accBlk = new StaticArray<i16>(MAX_MEM_ACCESSES);
export const accInst = new StaticArray<i16>(MAX_MEM_ACCESSES); // instruction index or -1
export const accDef = new StaticArray<i16>(MAX_MEM_ACCESSES);  // defining MemoryAccess ID
export const accPhiIn = new StaticArray<i16>(MAX_MEM_ACCESSES * 4);
export const accPhiInBlk = new StaticArray<i16>(MAX_MEM_ACCESSES * 4);
export const accPhiCount = new StaticArray<u8>(MAX_MEM_ACCESSES);

export const instMemAcc = new StaticArray<i16>(MAX_INSTS);
export const blkPhiStart = new StaticArray<i16>(MAX_BLKS);
export const blkPhiCount = new StaticArray<u8>(MAX_BLKS);

export let gNumAcc: i32 = 0;

const domFrontier = new StaticArray<u32>(MAX_BLKS);
const renameStack = new StaticArray<i16>(MAX_BLKS + 4);

function intersectDom(b1: i32, b2: i32): i32 {
  let f1 = b1;
  let f2 = b2;
  let guard: i32 = 0;
  while (f1 != f2 && guard < 64) {
    guard++;
    while (f1 > f2) {
      const id = <i32>unchecked(blkIdom[f1]);
      if (id < 0 || id == f1) break;
      f1 = id;
    }
    while (f2 > f1) {
      const id = <i32>unchecked(blkIdom[f2]);
      if (id < 0 || id == f2) break;
      f2 = id;
    }
  }
  return f1;
}

export function computeDomsAndPostDoms(): void {
  // 1. Forward dominators (entry = 0)
  for (let b: i32 = 0; b < gNumBlks; b++) {
    unchecked((blkIdom[b] = -1));
    unchecked((domFrontier[b] = 0));
  }
  unchecked((blkIdom[0] = 0));

  let changed = true;
  let iter: i32 = 0;
  while (changed && iter < 32) {
    changed = false;
    iter++;
    for (let b: i32 = 1; b < gNumBlks; b++) {
      const pc = <i32>unchecked(blkPredCount[b]);
      let newIdom: i32 = -1;
      for (let k: i32 = 0; k < pc; k++) {
        const p = <i32>unchecked(blkPreds[b * 4 + k]);
        if (p >= 0 && unchecked(blkIdom[p]) >= 0) {
          if (newIdom < 0) newIdom = p;
          else newIdom = intersectDom(p, newIdom);
        }
      }
      if (newIdom >= 0 && newIdom != <i32>unchecked(blkIdom[b])) {
        unchecked((blkIdom[b] = <i16>newIdom));
        changed = true;
      }
    }
  }

  // Dominance frontiers
  for (let b: i32 = 0; b < gNumBlks; b++) {
    const pc = <i32>unchecked(blkPredCount[b]);
    if (pc >= 2) {
      const idomB = <i32>unchecked(blkIdom[b]);
      for (let k: i32 = 0; k < pc; k++) {
        let runner = <i32>unchecked(blkPreds[b * 4 + k]);
        let guard: i32 = 0;
        while (runner >= 0 && runner != idomB && guard < 32) {
          guard++;
          unchecked((domFrontier[runner] |= 1 << b));
          const next = <i32>unchecked(blkIdom[runner]);
          if (next == runner || next < 0) break;
          runner = next;
        }
      }
    }
  }

  // 2. Post-dominators (exit = last block with no successors, or gNumBlks - 1)
  for (let b: i32 = 0; b < gNumBlks; b++) unchecked((blkPostIdom[b] = -1));
  let exitBlk = gNumBlks - 1;
  for (let b: i32 = 0; b < gNumBlks; b++) {
    if (unchecked(blkSucc0[b]) < 0 && unchecked(blkSucc1[b]) < 0) {
      exitBlk = b;
      break;
    }
  }
  unchecked((blkPostIdom[exitBlk] = <i16>exitBlk));

  changed = true;
  iter = 0;
  while (changed && iter < 32) {
    changed = false;
    iter++;
    for (let b = gNumBlks - 1; b >= 0; b--) {
      if (b == exitBlk) continue;
      const s0 = <i32>unchecked(blkSucc0[b]);
      const s1 = <i32>unchecked(blkSucc1[b]);
      let newPdom: i32 = -1;
      if (s0 >= 0 && unchecked(blkPostIdom[s0]) >= 0) newPdom = s0;
      if (s1 >= 0 && unchecked(blkPostIdom[s1]) >= 0) {
        if (newPdom < 0) newPdom = s1;
        else {
          // Intersect post-dom in reverse block order (smaller idx = closer to entry, larger = closer to exit)
          let f1 = newPdom;
          let f2 = s1;
          let g: i32 = 0;
          while (f1 != f2 && g < 64) {
            g++;
            while (f1 < f2) {
              const nx = <i32>unchecked(blkPostIdom[f1]);
              if (nx < 0 || nx == f1) break;
              f1 = nx;
            }
            while (f2 < f1) {
              const nx = <i32>unchecked(blkPostIdom[f2]);
              if (nx < 0 || nx == f2) break;
              f2 = nx;
            }
          }
          newPdom = f1;
        }
      }
      if (newPdom >= 0 && newPdom != <i32>unchecked(blkPostIdom[b])) {
        unchecked((blkPostIdom[b] = <i16>newPdom));
        changed = true;
      }
    }
  }
}

export function postDominates(pd: i32, node: i32): bool {
  let cur = node;
  let guard: i32 = 0;
  while (cur >= 0 && guard < 32) {
    if (cur == pd) return true;
    const next = <i32>unchecked(blkPostIdom[cur]);
    if (next == cur || next < 0) break;
    cur = next;
    guard++;
  }
  return false;
}

function allocAcc(kind: MemAccKind, blk: i16, inst: i16, def: i16): i16 {
  const id = <i16>gNumAcc;
  gNumAcc++;
  unchecked((accKind[id] = <u8>kind));
  unchecked((accBlk[id] = blk));
  unchecked((accInst[id] = inst));
  unchecked((accDef[id] = def));
  unchecked((accPhiCount[id] = 0));
  return id;
}

function renameMemSsaDfs(b: i32, curDef: i16): void {
  let activeDef = curDef;

  // Rename MemoryPhis defined in b
  const ps = <i32>unchecked(blkPhiStart[b]);
  const pc = <i32>unchecked(blkPhiCount[b]);
  for (let p: i32 = 0; p < pc; p++) {
    activeDef = <i16>(ps + p);
  }

  // Walk instructions in b
  const s = <i32>unchecked(blkStart[b]);
  const e = <i32>unchecked(blkEnd[b]);
  for (let i = s; i < e; i++) {
    if (unchecked(instDead[i]) != 0) continue;
    const op = <MemOp>unchecked(instOp[i]);
    if (op == MemOp.Store || op == MemOp.Memcpy || op == MemOp.Call) {
      const id = allocAcc(MemAccKind.Def, <i16>b, <i16>i, activeDef);
      unchecked((instMemAcc[i] = id));
      activeDef = id;
    } else if (op == MemOp.Load) {
      const id = allocAcc(MemAccKind.Use, <i16>b, <i16>i, activeDef);
      unchecked((instMemAcc[i] = id));
    }
  }

  // Populate MemoryPhi incoming operands in successors
  const s0 = <i32>unchecked(blkSucc0[b]);
  const s1 = <i32>unchecked(blkSucc1[b]);
  for (let edge: i32 = 0; edge < 2; edge++) {
    const succ = edge == 0 ? s0 : s1;
    if (succ < 0 || succ >= gNumBlks) continue;
    if (edge == 1 && succ == s0) continue;
    const spc = <i32>unchecked(blkPhiCount[succ]);
    if (spc > 0) {
      const phiId = <i32>unchecked(blkPhiStart[succ]);
      const slot = <i32>unchecked(accPhiCount[phiId]);
      if (slot < 4) {
        unchecked((accPhiIn[phiId * 4 + slot] = activeDef));
        unchecked((accPhiInBlk[phiId * 4 + slot] = <i16>b));
        unchecked((accPhiCount[phiId] = <u8>(slot + 1)));
      }
    }
  }

  // Recurse on dominator children
  for (let child: i32 = 0; child < gNumBlks; child++) {
    if (child != b && <i32>unchecked(blkIdom[child]) == b) {
      renameMemSsaDfs(child, activeDef);
    }
  }
}

export function buildMemorySSA(): void {
  computeDomsAndPostDoms();
  gNumAcc = 0;
  memory.fill(changetype<usize>(instMemAcc), 0xFF, <usize>(gNumInsts * 2));
  for (let b: i32 = 0; b < gNumBlks; b++) {
    unchecked((blkPhiStart[b] = 0));
    unchecked((blkPhiCount[b] = 0));
  }

  // Access 0 = MemoryLiveOnEntry
  allocAcc(MemAccKind.LiveOnEntry, 0, -1, 0);

  // Determine blocks containing MemoryDefs
  let defBlksMask: u32 = 0;
  for (let b: i32 = 0; b < gNumBlks; b++) {
    const s = <i32>unchecked(blkStart[b]);
    const e = <i32>unchecked(blkEnd[b]);
    for (let i = s; i < e; i++) {
      if (unchecked(instDead[i]) != 0) continue;
      const op = <MemOp>unchecked(instOp[i]);
      if (op == MemOp.Store || op == MemOp.Memcpy || op == MemOp.Call) {
        defBlksMask |= 1 << b;
        break;
      }
    }
  }

  // Insert MemoryPhis at IDF
  let work = defBlksMask;
  let hasPhi: u32 = 0;
  while (work != 0) {
    const b = <i32>ctz(work);
    work &= work - 1;
    let df = unchecked(domFrontier[b]);
    while (df != 0) {
      const f = <i32>ctz(df);
      df &= df - 1;
      if ((hasPhi & (1 << f)) == 0) {
        hasPhi |= 1 << f;
        const pid = allocAcc(MemAccKind.Phi, <i16>f, -1, 0);
        unchecked((blkPhiStart[f] = pid));
        unchecked((blkPhiCount[f] = 1));
        if ((defBlksMask & (1 << f)) == 0) {
          work |= 1 << f;
        }
      }
    }
  }

  renameMemSsaDfs(0, 0);
}
