// Wasm 3.0 Relaxed SIMD CAM Wakeup, Speculative Age-Flush, and BHT Update
import {
  RS_SIZE,
  NUM_REGS,
  rsBusyPtr,
  rsQjPtr,
  rsQkPtr,
  rsVjPtr,
  rsVkPtr,
  ratPtr,
  robValidPtr,
  robAgePtr,
} from "./state";

// Broadcast (robTag, value) on the Common Data Bus to all 32 Reservation Stations
// in parallel (4 RS entries per vector iteration) using i32x4.relaxed_laneselect.
export function simdCdbWakeup(robTag: i32, value: i32): void {
  const vTag = i32x4.splat(robTag);
  const vVal = i32x4.splat(value);
  const vNeg1 = i32x4.splat(-1);
  const vZero = i32x4.splat(0);

  for (let off: usize = 0; off < (<usize>RS_SIZE << 2); off += 16) {
    const busy = v128.load(rsBusyPtr + off);
    const busyMask = i32x4.ne(busy, vZero);

    // Wake up Qj -> Vj
    const qj = v128.load(rsQjPtr + off);
    const vj = v128.load(rsVjPtr + off);
    const matchJ = v128.and(busyMask, i32x4.eq(qj, vTag));
    const newVj = i32x4.relaxed_laneselect(vVal, vj, matchJ);
    const newQj = i32x4.relaxed_laneselect(vNeg1, qj, matchJ);
    v128.store(rsVjPtr + off, newVj);
    v128.store(rsQjPtr + off, newQj);

    // Wake up Qk -> Vk
    const qk = v128.load(rsQkPtr + off);
    const vk = v128.load(rsVkPtr + off);
    const matchK = v128.and(busyMask, i32x4.eq(qk, vTag));
    const newVk = i32x4.relaxed_laneselect(vVal, vk, matchK);
    const newQk = i32x4.relaxed_laneselect(vNeg1, qk, matchK);
    v128.store(rsVkPtr + off, newVk);
    v128.store(rsQkPtr + off, newQk);
  }
}

// Squash all entries in an SOA table whose age > branchAge using i32x4.relaxed_laneselect.
// Returns count of squashed valid entries.
export function simdSquashByAge(
  validPtr: usize,
  agePtr: usize,
  count: i32,
  branchAge: i32
): i32 {
  const vBranchAge = i32x4.splat(branchAge);
  const vZero = i32x4.splat(0);
  let squashed: i32 = 0;

  for (let off: usize = 0; off < (<usize>count << 2); off += 16) {
    const valid = v128.load(validPtr + off);
    const age = v128.load(agePtr + off);
    const isYounger = i32x4.gt_s(age, vBranchAge);
    const isValid = i32x4.ne(valid, vZero);
    const killMask = v128.and(isValid, isYounger);

    // Count killed lanes (bitmask of 4 lanes)
    const bm = i32x4.bitmask(killMask);
    if (bm != 0) {
      squashed += <i32>popcnt<u32>(<u32>bm);
      const newValid = i32x4.relaxed_laneselect(vZero, valid, killMask);
      v128.store(validPtr + off, newValid);
    }
  }
  return squashed;
}

// Restore the 32-entry RAT from a branch's ROB snapshot while clearing any
// tag that already committed before recovery (or has age >= branchAge).
export function simdRestoreRatFromSnapshot(snapBase: usize, branchAge: i32): void {
  const vZero = i32x4.splat(0);
  const vNeg1 = i32x4.splat(-1);

  for (let r: i32 = 0; r < NUM_REGS; r += 4) {
    const off: usize = <usize>r << 2;
    const snap = v128.load(snapBase + off);

    // Build validity mask for the 4 tags
    let m0: i32 = 0;
    let m1: i32 = 0;
    let m2: i32 = 0;
    let m3: i32 = 0;

    const t0 = i32x4.extract_lane(snap, 0);
    if (t0 >= 0 && load<i32>(robValidPtr + (<usize>t0 << 2)) != 0 && load<i32>(robAgePtr + (<usize>t0 << 2)) < branchAge) m0 = -1;
    const t1 = i32x4.extract_lane(snap, 1);
    if (t1 >= 0 && load<i32>(robValidPtr + (<usize>t1 << 2)) != 0 && load<i32>(robAgePtr + (<usize>t1 << 2)) < branchAge) m1 = -1;
    const t2 = i32x4.extract_lane(snap, 2);
    if (t2 >= 0 && load<i32>(robValidPtr + (<usize>t2 << 2)) != 0 && load<i32>(robAgePtr + (<usize>t2 << 2)) < branchAge) m2 = -1;
    const t3 = i32x4.extract_lane(snap, 3);
    if (t3 >= 0 && load<i32>(robValidPtr + (<usize>t3 << 2)) != 0 && load<i32>(robAgePtr + (<usize>t3 << 2)) < branchAge) m3 = -1;

    const keepMask = i32x4(m0, m1, m2, m3);
    const cleaned = i32x4.relaxed_laneselect(snap, vNeg1, keepMask);
    // Guarantee r0 is never renamed
    if (r == 0) {
      v128.store(ratPtr, i32x4.replace_lane(cleaned, 0, -1));
    } else {
      v128.store(ratPtr + off, cleaned);
    }
  }
  // Keep compiler from dropping vZero if unused
  if (i32x4.extract_lane(vZero, 0) != 0) unreachable();
}

// 2-bit saturating counter next-state LUT using i8x16.relaxed_swizzle
// Indices 0..3: not-taken transition [0->0, 1->0, 2->1, 3->2]
// Indices 4..7: taken transition     [0->1, 1->2, 2->3, 3->3]
export function simdBhtNextState(curState: u8, taken: bool): u8 {
  const lut = i8x16(
    0, 0, 1, 2,
    1, 2, 3, 3,
    0, 0, 1, 2,
    1, 2, 3, 3
  );
  const idx: u8 = (curState & 3) | (taken ? 4 : 0);
  const res = i8x16.relaxed_swizzle(lut, i8x16.splat(<i8>idx));
  return <u8>i8x16.extract_lane_u(res, 0);
}
