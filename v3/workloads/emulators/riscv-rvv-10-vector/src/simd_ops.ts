// Wasm 3.0 Relaxed-SIMD Acceleration for RVV 1.0 Tail/Mask Policies, VRGATHER, & Reductions
import { VLEN_BYTES, vregPtr, incTailFills } from "./state";

@inline
export function vregBase(vr: u32): usize {
  return vregPtr + (<usize>(vr & 31) << 5);
}

// Agnostic policy fill on tail/masked-off lanes using i8x16.relaxed_laneselect.
// Sets bytes >= activeByteEnd (up to groupByteLen) to 0xFF when agnostic=true.
export function simdFillTailBytes(
  baseReg: u32,
  activeByteEnd: u32,
  groupByteLen: u32
): void {
  if (activeByteEnd >= groupByteLen) return;
  let vAllOnes = i8x16.splat(-1);
  let vOffsets = i8x16(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
  let byteOff: u32 = activeByteEnd & ~15;

  while (byteOff < groupByteLen) {
    let reg = baseReg + (byteOff >> 5);
    let inRegOff = byteOff & 31;
    let ptr = vregBase(reg) + <usize>inRegOff;
    let cur = v128.load(ptr);

    let remainActive: i32 = <i32>activeByteEnd - <i32>byteOff;
    let vThresh = i8x16.splat(<i8>(remainActive > 16 ? 16 : (remainActive < 0 ? 0 : remainActive)));
    // mask = (offset >= remainActive) -> lane gets 0xFF
    let tailMask = i8x16.ge_s(vOffsets, vThresh);
    let updated = i8x16.relaxed_laneselect(vAllOnes, cur, tailMask);
    v128.store(ptr, updated);

    byteOff += 16;
  }
  incTailFills(<u64>(groupByteLen - activeByteEnd));
}

// Fast 16-byte vrgather.vv chunk via i8x16.relaxed_swizzle for indices in [0..15]
export function simdGather16(
  srcPtr: usize,
  idxPtr: usize,
  dstPtr: usize,
  count: u32
): void {
  let srcVec = v128.load(srcPtr);
  let idxVec = v128.load(idxPtr);
  // Clamp out-of-range indices (>= 16) to 0x80 so relaxed_swizzle or post-mask zeros them
  let vMax = i8x16.splat(16);
  let inRange = i8x16.lt_u(idxVec, vMax);
  let swizzled = i8x16.relaxed_swizzle(srcVec, idxVec);
  let masked = v128.and(swizzled, inRange);

  // Preserve bytes >= count if count < 16
  if (count >= 16) {
    v128.store(dstPtr, masked);
  } else {
    let old = v128.load(dstPtr);
    let vOff = i8x16(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
    let keepNew = i8x16.lt_s(vOff, i8x16.splat(<i8>count));
    v128.store(dstPtr, i8x16.relaxed_laneselect(masked, old, keepNew));
  }
}

// Parallel 4-lane int32 vector sum reduction over `nregs` consecutive 256-bit registers
export function simdSumI32Group(baseReg: u32, nregs: u32, activeElems: u32): i32 {
  let acc = i32x4.splat(0);
  let elemsLeft = activeElems;
  for (let r: u32 = 0; r < nregs && elemsLeft > 0; r++) {
    let p = vregBase(baseReg + r);
    let lo = v128.load(p);
    let hi = v128.load(p + 16);
    if (elemsLeft >= 8) {
      acc = i32x4.add(acc, i32x4.add(lo, hi));
      elemsLeft -= 8;
    } else {
      let vOff = i32x4(0, 1, 2, 3);
      let mLo = i32x4.lt_s(vOff, i32x4.splat(<i32>(elemsLeft > 4 ? 4 : elemsLeft)));
      let z = i32x4.splat(0);
      acc = i32x4.add(acc, i32x4.relaxed_laneselect(lo, z, mLo));
      if (elemsLeft > 4) {
        let mHi = i32x4.lt_s(vOff, i32x4.splat(<i32>(elemsLeft - 4)));
        acc = i32x4.add(acc, i32x4.relaxed_laneselect(hi, z, mHi));
      }
      elemsLeft = 0;
    }
  }
  return (
    i32x4.extract_lane(acc, 0) +
    i32x4.extract_lane(acc, 1) +
    i32x4.extract_lane(acc, 2) +
    i32x4.extract_lane(acc, 3)
  );
}

// Masked vector merge for 32-bit elements using i32x4.relaxed_laneselect
export function simdMergeI32(
  vs2Reg: u32,
  vs1Reg: u32,
  vdReg: u32,
  vl: u32,
  maskBits: u32
): void {
  let base2 = vregBase(vs2Reg);
  let base1 = vregBase(vs1Reg);
  let based = vregBase(vdReg);
  let regCount = (vl + 7) >> 3;
  for (let r: u32 = 0; r < regCount; r++) {
    let off = <usize>r << 5;
    let baseIdx = r << 3;
    for (let half: u32 = 0; half < 2; half++) {
      let hOff = off + (<usize>half << 4);
      let idx = baseIdx + (half << 2);
      if (idx >= vl) break;
      let a = v128.load(base2 + hOff);
      let b = v128.load(base1 + hOff);
      let m0: i32 = ((maskBits >> (idx + 0)) & 1) != 0 ? -1 : 0;
      let m1: i32 = ((maskBits >> (idx + 1)) & 1) != 0 ? -1 : 0;
      let m2: i32 = ((maskBits >> (idx + 2)) & 1) != 0 ? -1 : 0;
      let m3: i32 = ((maskBits >> (idx + 3)) & 1) != 0 ? -1 : 0;
      let mVec = i32x4(m0, m1, m2, m3);
      let merged = i32x4.relaxed_laneselect(b, a, mVec);
      if (idx + 4 <= vl) {
        v128.store(based + hOff, merged);
      } else {
        let old = v128.load(based + hOff);
        let rem = <i32>(vl - idx);
        let activeMask = i32x4.lt_s(i32x4(0, 1, 2, 3), i32x4.splat(rem));
        v128.store(based + hOff, i32x4.relaxed_laneselect(merged, old, activeMask));
      }
    }
  }
}

export function clearVectorGroup(baseReg: u32, nregs: u32): void {
  let z = i32x4.splat(0);
  for (let r: u32 = 0; r < nregs; r++) {
    let p = vregBase(baseReg + r);
    v128.store(p, z);
    v128.store(p + 16, z);
  }
}

export function vregAddr(baseReg: u32, elemIdx: u32, sewBytes: u32): usize {
  let byteOff = elemIdx * sewBytes;
  let reg = baseReg + (byteOff >> 5);
  let inReg = byteOff & 31;
  return vregBase(reg) + <usize>inReg;
}
