// Static CFG & Memory IR for MemorySSA-backed Dead Store Elimination

export const MAX_OBJS: i32 = 8;
export const OBJ_BYTES: i32 = 16; // 16 bytes per memory object -> fits 1x v128!
export const MAX_BLKS: i32 = 24;
export const MAX_INSTS: i32 = 192;

export enum MemOp {
  Nop = 0,
  Store = 1,   // obj[off..off+size] = val (deterministic 32/64/8-bit pattern)
  Load = 2,    // acc ^= read(obj[off..off+size])
  Memcpy = 3,  // dstObj[dstOff..+size] = srcObj[srcOff..+size]
  Call = 4,    // opaque call: reads readMask, writes writeMask (bitmask of objs)
  Jump = 5,
  Br = 6,      // branch on deterministic runtime predicate (arg = condBit)
  Ret = 7,     // returns observable acc + surviving escaping objs
}

// Memory object escaping flags (1 = local stack alloca dead on Ret, 0 = escaping/global)
export const objIsLocal = new StaticArray<u8>(MAX_OBJS);

// Instruction arrays
export const instOp = new StaticArray<u8>(MAX_INSTS);
export const instBlk = new StaticArray<i16>(MAX_INSTS);
export const instObj = new StaticArray<i8>(MAX_INSTS);
export const instOff = new StaticArray<u8>(MAX_INSTS);
export const instSize = new StaticArray<u8>(MAX_INSTS);
export const instSrcObj = new StaticArray<i8>(MAX_INSTS);
export const instSrcOff = new StaticArray<u8>(MAX_INSTS);
export const instVal = new StaticArray<u64>(MAX_INSTS);
export const instT0 = new StaticArray<i16>(MAX_INSTS);
export const instT1 = new StaticArray<i16>(MAX_INSTS);
export const instDead = new StaticArray<u8>(MAX_INSTS);

// Block arrays
export const blkStart = new StaticArray<i16>(MAX_BLKS);
export const blkEnd = new StaticArray<i16>(MAX_BLKS);
export const blkSucc0 = new StaticArray<i16>(MAX_BLKS);
export const blkSucc1 = new StaticArray<i16>(MAX_BLKS);
export const blkPredCount = new StaticArray<u8>(MAX_BLKS);
export const blkPreds = new StaticArray<i16>(MAX_BLKS * 4);
export const blkIdom = new StaticArray<i16>(MAX_BLKS);
export const blkPostIdom = new StaticArray<i16>(MAX_BLKS);

export let gNumBlks: i32 = 0;
export let gNumInsts: i32 = 0;
export let gNumObjs: i32 = 0;

export function resetCfg(): void {
  gNumBlks = 0;
  gNumInsts = 0;
  gNumObjs = 0;
  memory.fill(changetype<usize>(objIsLocal), 0, <usize>MAX_OBJS);
  memory.fill(changetype<usize>(instDead), 0, <usize>MAX_INSTS);
  for (let b: i32 = 0; b < MAX_BLKS; b++) {
    unchecked((blkStart[b] = 0));
    unchecked((blkEnd[b] = 0));
    unchecked((blkSucc0[b] = -1));
    unchecked((blkSucc1[b] = -1));
    unchecked((blkPredCount[b] = 0));
    unchecked((blkIdom[b] = -1));
    unchecked((blkPostIdom[b] = -1));
  }
}

export function beginBlock(): i16 {
  const b = <i16>gNumBlks;
  gNumBlks++;
  unchecked((blkStart[b] = <i16>gNumInsts));
  unchecked((blkEnd[b] = <i16>gNumInsts));
  return b;
}

export function endBlock(b: i16): void {
  unchecked((blkEnd[b] = <i16>gNumInsts));
}

export function addInst(
  blk: i16,
  op: MemOp,
  obj: i8,
  off: u8,
  size: u8,
  srcObj: i8,
  srcOff: u8,
  val: u64,
  t0: i16,
  t1: i16
): i32 {
  const idx = gNumInsts++;
  unchecked((instOp[idx] = <u8>op));
  unchecked((instBlk[idx] = blk));
  unchecked((instObj[idx] = obj));
  unchecked((instOff[idx] = off));
  unchecked((instSize[idx] = size));
  unchecked((instSrcObj[idx] = srcObj));
  unchecked((instSrcOff[idx] = srcOff));
  unchecked((instVal[idx] = val));
  unchecked((instT0[idx] = t0));
  unchecked((instT1[idx] = t1));
  unchecked((instDead[idx] = 0));
  unchecked((blkEnd[blk] = <i16>gNumInsts));
  return idx;
}

export function finalizeCfgEdges(): void {
  for (let b: i32 = 0; b < gNumBlks; b++) {
    unchecked((blkPredCount[b] = 0));
    unchecked((blkSucc0[b] = -1));
    unchecked((blkSucc1[b] = -1));
  }
  for (let b: i32 = 0; b < gNumBlks; b++) {
    const s = <i32>unchecked(blkStart[b]);
    const e = <i32>unchecked(blkEnd[b]);
    if (e > s) {
      const last = e - 1;
      const op = <MemOp>unchecked(instOp[last]);
      if (op == MemOp.Jump) {
        unchecked((blkSucc0[b] = unchecked(instT0[last])));
      } else if (op == MemOp.Br) {
        unchecked((blkSucc0[b] = unchecked(instT0[last])));
        unchecked((blkSucc1[b] = unchecked(instT1[last])));
      }
    }
    const s0 = <i32>unchecked(blkSucc0[b]);
    const s1 = <i32>unchecked(blkSucc1[b]);
    if (s0 >= 0 && s0 < gNumBlks) {
      const pc = <i32>unchecked(blkPredCount[s0]);
      if (pc < 4) {
        unchecked((blkPreds[s0 * 4 + pc] = <i16>b));
        unchecked((blkPredCount[s0] = <u8>(pc + 1)));
      }
    }
    if (s1 >= 0 && s1 < gNumBlks && s1 != s0) {
      const pc = <i32>unchecked(blkPredCount[s1]);
      if (pc < 4) {
        unchecked((blkPreds[s1 * 4 + pc] = <i16>b));
        unchecked((blkPredCount[s1] = <u8>(pc + 1)));
      }
    }
  }
}

export function setNumObjs(n: i32): void {
  gNumObjs = n;
}

// Concrete memory simulator for verifying exact semantic equivalence before & after DSE
const simMem = new StaticArray<u8>(MAX_OBJS * OBJ_BYTES);

export function simulateCfg(branchMask: u32): u64 {
  // Deterministic non-zero initial memory pattern
  for (let i: i32 = 0; i < MAX_OBJS * OBJ_BYTES; i++) {
    unchecked((simMem[i] = <u8>((i * 37 + 13) & 0xFF)));
  }

  let acc: u64 = 0xcbf29ce484222325;
  let curBlk: i32 = 0;
  let steps: i32 = 0;

  while (curBlk >= 0 && curBlk < gNumBlks && steps < 512) {
    steps++;
    const s = <i32>unchecked(blkStart[curBlk]);
    const e = <i32>unchecked(blkEnd[curBlk]);
    let nextBlk: i32 = -1;

    for (let i = s; i < e; i++) {
      if (unchecked(instDead[i]) != 0) continue;
      const op = <MemOp>unchecked(instOp[i]);
      const obj = <i32>unchecked(instObj[i]);
      const off = <i32>unchecked(instOff[i]);
      const sz = <i32>unchecked(instSize[i]);

      if (op == MemOp.Store) {
        let v = unchecked(instVal[i]);
        const base = obj * OBJ_BYTES + off;
        for (let b: i32 = 0; b < sz; b++) {
          unchecked((simMem[base + b] = <u8>(v & 0xFF)));
          v = (v >>> 8) | (v << 56);
        }
      } else if (op == MemOp.Load) {
        const base = obj * OBJ_BYTES + off;
        for (let b: i32 = 0; b < sz; b++) {
          acc ^= <u64>unchecked(simMem[base + b]);
          acc *= 1099511628211;
        }
      } else if (op == MemOp.Memcpy) {
        const srcObj = <i32>unchecked(instSrcObj[i]);
        const srcOff = <i32>unchecked(instSrcOff[i]);
        const dstPtr = changetype<usize>(simMem) + <usize>(obj * OBJ_BYTES + off);
        const srcPtr = changetype<usize>(simMem) + <usize>(srcObj * OBJ_BYTES + srcOff);
        memory.copy(dstPtr, srcPtr, <usize>sz);
      } else if (op == MemOp.Call) {
        const readMask = <u32>unchecked(instVal[i]);
        const writeMask = <u32>(unchecked(instVal[i]) >>> 16);
        for (let o: i32 = 0; o < gNumObjs; o++) {
          if ((readMask & (1 << o)) != 0) {
            for (let b: i32 = 0; b < OBJ_BYTES; b++) {
              acc ^= <u64>unchecked(simMem[o * OBJ_BYTES + b]);
              acc *= 1099511628211;
            }
          }
          if ((writeMask & (1 << o)) != 0) {
            for (let b: i32 = 0; b < OBJ_BYTES; b++) {
              unchecked((simMem[o * OBJ_BYTES + b] ^= <u8>(0x5A + b)));
            }
          }
        }
      } else if (op == MemOp.Jump) {
        nextBlk = <i32>unchecked(instT0[i]);
        break;
      } else if (op == MemOp.Br) {
        const bit = <i32>unchecked(instVal[i]) & 31;
        nextBlk = ((branchMask >> bit) & 1) != 0 ? <i32>unchecked(instT0[i]) : <i32>unchecked(instT1[i]);
        break;
      } else if (op == MemOp.Ret) {
        nextBlk = -1;
        break;
      }
    }
    curBlk = nextBlk;
  }

  // Mix all surviving non-local (escaping) memory objects into observable digest
  for (let o: i32 = 0; o < gNumObjs; o++) {
    if (unchecked(objIsLocal[o]) != 0) continue;
    for (let b: i32 = 0; b < OBJ_BYTES; b++) {
      acc ^= <u64>unchecked(simMem[o * OBJ_BYTES + b]);
      acc *= 1099511628211;
    }
  }
  return acc;
}
