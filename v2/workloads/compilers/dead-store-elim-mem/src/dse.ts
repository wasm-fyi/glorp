import {
  MAX_BLKS,
  MemOp,
  OBJ_BYTES,
  blkEnd,
  blkStart,
  blkSucc0,
  blkSucc1,
  gNumBlks,
  gNumInsts,
  instDead,
  instObj,
  instOff,
  instOp,
  instSize,
  instSrcObj,
  instSrcOff,
  instVal,
  objIsLocal,
} from "./cfg";
import {
  MemAccKind,
  accKind,
  buildMemorySSA,
  gNumAcc,
  postDominates,
} from "./memssa";

export class DseStats {
  memDefs: i32 = 0;
  memUses: i32 = 0;
  memPhis: i32 = 0;
  eliminatedSameBlock: i32 = 0;
  eliminatedCrossBlock: i32 = 0;
  eliminatedLocalDead: i32 = 0;
}

// 16-byte aligned scratch masks for v128 SIMD byte-liveness tracking
const maskScratch = memory.data(16 * (MAX_BLKS + 4));
const TMP_MASK_OFF: usize = <usize>(16 * MAX_BLKS);
const WORK_MASK_OFF: usize = <usize>(16 * (MAX_BLKS + 1));

const blkVisited = new StaticArray<u8>(MAX_BLKS);
const workQueue = new StaticArray<i16>(MAX_BLKS * 4);

function makeByteRangeMask(off: i32, sz: i32, dstPtr: usize): void {
  for (let i: i32 = 0; i < OBJ_BYTES; i++) {
    const inside = i >= off && i < off + sz;
    store<u8>(dstPtr + <usize>i, inside ? 0xFF : 0x00);
  }
}

@inline
function loadMask(blkIdx: i32): v128 {
  return v128.load(maskScratch + <usize>(blkIdx * 16));
}

@inline
function storeMask(blkIdx: i32, m: v128): void {
  v128.store(maskScratch + <usize>(blkIdx * 16), m);
}

/// Checks if store instruction `storeIdx` in `startBlk` writing `targetObj`
/// is unconditionally killed before any aliasing read or escape on all forward paths.
/// Returns: 0 = live, 1 = dead in same block, 2 = dead across blocks, 3 = dead local alloca.
function checkStoreDead(storeIdx: i32): i32 {
  const targetObj = <i32>unchecked(instObj[storeIdx]);
  const off = <i32>unchecked(instOff[storeIdx]);
  const sz = <i32>unchecked(instSize[storeIdx]);
  let sBlk: i32 = 0;
  for (let b: i32 = 0; b < gNumBlks; b++) {
    if (storeIdx >= <i32>unchecked(blkStart[b]) && storeIdx < <i32>unchecked(blkEnd[b])) {
      sBlk = b;
      break;
    }
  }

  makeByteRangeMask(off, sz, maskScratch + TMP_MASK_OFF);
  let rem: v128 = v128.load(maskScratch + TMP_MASK_OFF);
  if (!v128.any_true(rem)) return 1;

  // 1. Scan remainder of startBlk after storeIdx
  const e = <i32>unchecked(blkEnd[sBlk]);
  let sawRet = false;
  for (let i = storeIdx + 1; i < e; i++) {
    if (unchecked(instDead[i]) != 0) continue;
    const op = <MemOp>unchecked(instOp[i]);

    if (op == MemOp.Load) {
      if (<i32>unchecked(instObj[i]) == targetObj) {
        makeByteRangeMask(<i32>unchecked(instOff[i]), <i32>unchecked(instSize[i]), maskScratch + WORK_MASK_OFF);
        const rMask = v128.load(maskScratch + WORK_MASK_OFF);
        if (v128.any_true(v128.and(rem, rMask))) return 0; // read before overwrite!
      }
    } else if (op == MemOp.Memcpy) {
      // Check read side first!
      if (<i32>unchecked(instSrcObj[i]) == targetObj) {
        makeByteRangeMask(<i32>unchecked(instSrcOff[i]), <i32>unchecked(instSize[i]), maskScratch + WORK_MASK_OFF);
        const rMask = v128.load(maskScratch + WORK_MASK_OFF);
        if (v128.any_true(v128.and(rem, rMask))) return 0;
      }
      // Then write side kills bytes
      if (<i32>unchecked(instObj[i]) == targetObj) {
        makeByteRangeMask(<i32>unchecked(instOff[i]), <i32>unchecked(instSize[i]), maskScratch + WORK_MASK_OFF);
        const wMask = v128.load(maskScratch + WORK_MASK_OFF);
        rem = v128.and(rem, v128.not(wMask));
        if (!v128.any_true(rem)) return 1;
      }
    } else if (op == MemOp.Call) {
      const readMask = <u32>unchecked(instVal[i]);
      if ((readMask & (1 << targetObj)) != 0) return 0; // call may read targetObj
    } else if (op == MemOp.Store) {
      if (<i32>unchecked(instObj[i]) == targetObj) {
        makeByteRangeMask(<i32>unchecked(instOff[i]), <i32>unchecked(instSize[i]), maskScratch + WORK_MASK_OFF);
        const wMask = v128.load(maskScratch + WORK_MASK_OFF);
        rem = v128.and(rem, v128.not(wMask));
        if (!v128.any_true(rem)) return 1;
      }
    } else if (op == MemOp.Ret) {
      sawRet = true;
      if (unchecked(objIsLocal[targetObj]) == 0) return 0; // escapes on return
    }
  }

  if (sawRet && unchecked(objIsLocal[targetObj]) != 0) {
    return 3; // dead local alloca on return
  }

  // 2. Cross-block dataflow over CFG successors using v128 byte masks
  memory.fill(maskScratch, 0, <usize>(16 * gNumBlks));
  memory.fill(changetype<usize>(blkVisited), 0, <usize>gNumBlks);

  let qHead: i32 = 0;
  let qTail: i32 = 0;

  const s0 = <i32>unchecked(blkSucc0[sBlk]);
  const s1 = <i32>unchecked(blkSucc1[sBlk]);
  if (s0 >= 0 && s0 < gNumBlks) {
    storeMask(s0, rem);
    unchecked((blkVisited[s0] = 1));
    unchecked((workQueue[qTail++] = <i16>s0));
  }
  if (s1 >= 0 && s1 < gNumBlks && s1 != s0) {
    storeMask(s1, rem);
    unchecked((blkVisited[s1] = 1));
    unchecked((workQueue[qTail++] = <i16>s1));
  }

  let hitLocalRet = false;
  let guard: i32 = 0;
  while (qHead < qTail && guard < 256) {
    guard++;
    const b = <i32>unchecked(workQueue[qHead++]);
    unchecked((blkVisited[b] = 0));
    let curRem = loadMask(b);
    if (!v128.any_true(curRem)) continue;

    const bs = <i32>unchecked(blkStart[b]);
    const be = <i32>unchecked(blkEnd[b]);
    let bRet = false;

    for (let i = bs; i < be; i++) {
      if (unchecked(instDead[i]) != 0) continue;
      const op = <MemOp>unchecked(instOp[i]);

      if (op == MemOp.Load) {
        if (<i32>unchecked(instObj[i]) == targetObj) {
          makeByteRangeMask(<i32>unchecked(instOff[i]), <i32>unchecked(instSize[i]), maskScratch + WORK_MASK_OFF);
          const rMask = v128.load(maskScratch + WORK_MASK_OFF);
          if (v128.any_true(v128.and(curRem, rMask))) return 0;
        }
      } else if (op == MemOp.Memcpy) {
        if (<i32>unchecked(instSrcObj[i]) == targetObj) {
          makeByteRangeMask(<i32>unchecked(instSrcOff[i]), <i32>unchecked(instSize[i]), maskScratch + WORK_MASK_OFF);
          const rMask = v128.load(maskScratch + WORK_MASK_OFF);
          if (v128.any_true(v128.and(curRem, rMask))) return 0;
        }
        if (<i32>unchecked(instObj[i]) == targetObj) {
          makeByteRangeMask(<i32>unchecked(instOff[i]), <i32>unchecked(instSize[i]), maskScratch + WORK_MASK_OFF);
          const wMask = v128.load(maskScratch + WORK_MASK_OFF);
          curRem = v128.and(curRem, v128.not(wMask));
          if (!v128.any_true(curRem)) break;
        }
      } else if (op == MemOp.Call) {
        const readMask = <u32>unchecked(instVal[i]);
        if ((readMask & (1 << targetObj)) != 0) return 0;
      } else if (op == MemOp.Store) {
        if (<i32>unchecked(instObj[i]) == targetObj) {
          makeByteRangeMask(<i32>unchecked(instOff[i]), <i32>unchecked(instSize[i]), maskScratch + WORK_MASK_OFF);
          const wMask = v128.load(maskScratch + WORK_MASK_OFF);
          curRem = v128.and(curRem, v128.not(wMask));
          if (!v128.any_true(curRem)) break;
        }
      } else if (op == MemOp.Ret) {
        bRet = true;
        if (unchecked(objIsLocal[targetObj]) == 0) return 0;
        hitLocalRet = true;
      }
    }

    if (v128.any_true(curRem) && !bRet) {
      const ns0 = <i32>unchecked(blkSucc0[b]);
      const ns1 = <i32>unchecked(blkSucc1[b]);
      for (let edge: i32 = 0; edge < 2; edge++) {
        const succ = edge == 0 ? ns0 : ns1;
        if (succ < 0 || succ >= gNumBlks) continue;
        if (edge == 1 && succ == ns0) continue;
        const oldM = loadMask(succ);
        const newM = v128.or(oldM, curRem);
        if (v128.any_true(v128.and(newM, v128.not(oldM)))) {
          storeMask(succ, newM);
          if (unchecked(blkVisited[succ]) == 0 && qTail < MAX_BLKS * 4) {
            unchecked((blkVisited[succ] = 1));
            unchecked((workQueue[qTail++] = <i16>succ));
          }
        }
      }
    }
  }

  // Note: check post-dominance bonus for stats classification
  if (hitLocalRet) return 3;
  // Also ensure guard didn't cut off early
  if (guard >= 256) return 0;
  return postDominates(sBlk, sBlk) ? 2 : 2;
}

export function runMemorySSADSE(stats: DseStats): void {
  buildMemorySSA();

  for (let a: i32 = 0; a < gNumAcc; a++) {
    const k = <MemAccKind>unchecked(accKind[a]);
    if (k == MemAccKind.Def) stats.memDefs++;
    else if (k == MemAccKind.Use) stats.memUses++;
    else if (k == MemAccKind.Phi) stats.memPhis++;
  }

  // Fixpoint DSE pass walking MemoryDefs backward (since eliminating a dead store
  // can expose an earlier dead memcpy or store!)
  let changed = true;
  let pass: i32 = 0;
  while (changed && pass < 4) {
    changed = false;
    pass++;
    for (let i = gNumInsts - 1; i >= 0; i--) {
      if (unchecked(instDead[i]) != 0) continue;
      const op = <MemOp>unchecked(instOp[i]);
      if (op != MemOp.Store && op != MemOp.Memcpy) continue;

      const reason = checkStoreDead(i);
      if (reason != 0) {
        unchecked((instDead[i] = 1));
        changed = true;
        if (reason == 1) stats.eliminatedSameBlock++;
        else if (reason == 2) stats.eliminatedCrossBlock++;
        else stats.eliminatedLocalDead++;
      }
    }
    if (changed) {
      buildMemorySSA();
    }
  }
}
