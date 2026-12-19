// Wasm 3.0 Deterministic Relaxed SIMD for CDC 6600 Scoreboard & PPU Barrel
import {
  UNIT_SLOTS,
  STAGE_EXEC,
  unitBusyPtr,
  unitStagePtr,
  unitFjPtr,
  unitFkPtr,
  unitQjPtr,
  unitQkPtr,
  unitRjPtr,
  unitRkPtr,
  unitRemCyclesPtr,
  unitIdVecPtr,
  ppuActivePtr,
} from "./state";

// Scan all 10 functional units (padded to 12 = 3 x i32x4) for WAR hazards:
// Another active unit u != selfUnit still has an unread operand referencing fi or fi2
// (i.e. (Fj[u] == fi && Rj[u] == 1) || (Fk[u] == fi && Rk[u] == 1), etc.).
// Uses i32x4.relaxed_laneselect with canonical 0 / -1 masks.
export function simdCheckWarHazard(fi: i32, fi2: i32, selfUnit: i32): i32 {
  const vZero = i32x4.splat(0);
  const vOne  = i32x4.splat(1);
  const vFi   = i32x4.splat(fi);
  const vFi2  = i32x4.splat(fi2);
  const vSelf = i32x4.splat(selfUnit);
  const hasFi2 = fi2 >= 0;

  let hazardAny: i32 = 0;

  for (let off: usize = 0; off < (<usize>UNIT_SLOTS << 2); off += 16) {
    const busy = v128.load(unitBusyPtr + off);
    const ids  = v128.load(unitIdVecPtr + off);
    const activeOther = v128.and(i32x4.ne(busy, vZero), i32x4.ne(ids, vSelf));

    if (i32x4.bitmask(activeOther) == 0) continue;

    const fj = v128.load(unitFjPtr + off);
    const fk = v128.load(unitFkPtr + off);
    const rj = v128.load(unitRjPtr + off);
    const rk = v128.load(unitRkPtr + off);

    const rjReady = i32x4.eq(rj, vOne);
    const rkReady = i32x4.eq(rk, vOne);

    let warJ = v128.and(i32x4.eq(fj, vFi), rjReady);
    let warK = v128.and(i32x4.eq(fk, vFi), rkReady);

    if (hasFi2) {
      warJ = v128.or(warJ, v128.and(i32x4.eq(fj, vFi2), rjReady));
      warK = v128.or(warK, v128.and(i32x4.eq(fk, vFi2), rkReady));
    }

    const warMask = v128.and(activeOther, v128.or(warJ, warK));
    const laneFlag = i32x4.relaxed_laneselect(vOne, vZero, warMask);
    const bm = i32x4.bitmask(i32x4.ne(laneFlag, vZero));
    if (bm != 0) {
      hazardAny = 1;
      break;
    }
  }
  return hazardAny;
}

// Clear RAW dependencies across all functional units when `producerUnit` writes back:
// Any active unit waiting on Qj == producerUnit gets Qj = -1, Rj = 1 (and likewise Qk/Rk).
// Returns total woken operand count.
export function simdClearRawDependencies(producerUnit: i32): i32 {
  const vZero = i32x4.splat(0);
  const vOne  = i32x4.splat(1);
  const vNeg1 = i32x4.splat(-1);
  const vProd = i32x4.splat(producerUnit);
  let woken: i32 = 0;

  for (let off: usize = 0; off < (<usize>UNIT_SLOTS << 2); off += 16) {
    const busy = v128.load(unitBusyPtr + off);
    const active = i32x4.ne(busy, vZero);
    if (i32x4.bitmask(active) == 0) continue;

    const qj = v128.load(unitQjPtr + off);
    const rj = v128.load(unitRjPtr + off);
    const matchJ = v128.and(active, i32x4.eq(qj, vProd));
    const bmJ = i32x4.bitmask(matchJ);
    if (bmJ != 0) {
      woken += <i32>popcnt<u32>(<u32>bmJ);
      v128.store(unitQjPtr + off, i32x4.relaxed_laneselect(vNeg1, qj, matchJ));
      v128.store(unitRjPtr + off, i32x4.relaxed_laneselect(vOne, rj, matchJ));
    }

    const qk = v128.load(unitQkPtr + off);
    const rk = v128.load(unitRkPtr + off);
    const matchK = v128.and(active, i32x4.eq(qk, vProd));
    const bmK = i32x4.bitmask(matchK);
    if (bmK != 0) {
      woken += <i32>popcnt<u32>(<u32>bmK);
      v128.store(unitQkPtr + off, i32x4.relaxed_laneselect(vNeg1, qk, matchK));
      v128.store(unitRkPtr + off, i32x4.relaxed_laneselect(vOne, rk, matchK));
    }
  }
  return woken;
}

// Decrement remaining execution cycles for all units in STAGE_EXEC using
// i32x4.relaxed_laneselect. Returns 12-bit mask of units that reached remCycles <= 0.
export function simdTickExecUnits(): i32 {
  const vZero = i32x4.splat(0);
  const vOne  = i32x4.splat(1);
  const vExec = i32x4.splat(STAGE_EXEC);
  let doneMask: i32 = 0;

  for (let i: i32 = 0; i < 3; i++) {
    const off: usize = <usize>i << 4;
    const stage = v128.load(unitStagePtr + off);
    const isExec = i32x4.eq(stage, vExec);
    if (i32x4.bitmask(isExec) == 0) continue;

    const rem = v128.load(unitRemCyclesPtr + off);
    const dec = i32x4.sub(rem, vOne);
    const nextRem = i32x4.relaxed_laneselect(dec, rem, isExec);
    // Clamp non-negative
    const clamped = i32x4.relaxed_laneselect(vZero, nextRem, i32x4.lt_s(nextRem, vZero));
    v128.store(unitRemCyclesPtr + off, clamped);

    const finished = v128.and(isExec, i32x4.le_s(clamped, vZero));
    const bm = i32x4.bitmask(finished);
    doneMask |= bm << (i << 2);
  }
  return doneMask;
}

// Barrel-and-Slot ring next-slot permutation via i8x16.relaxed_swizzle (indices 0..15)
// Maps current slot 0..9 -> next slot (cur + 1) % 10, deterministic across all runtimes.
export function simdBarrelNextSlot(curSlot: i32): i32 {
  const ringLut = i8x16(
    1, 2, 3, 4, 5, 6, 7, 8,
    9, 0, 0, 0, 0, 0, 0, 0
  );
  const idx = i8x16.splat(<i8>(curSlot & 15));
  const swiz = i8x16.relaxed_swizzle(ringLut, idx);
  return <i32>i8x16.extract_lane_u(swiz, 0);
}

// Compute deterministic weighted scoreboard + PPU activity score per cycle using
// f32x4.relaxed_madd with exact small integer values (guaranteed bit-exact across IEEE/FMA).
export function simdComputeCycleActivityScore(
  execUnitsCount: i32,
  stalledUnitsCount: i32
): u64 {
  const activePpu0 = v128.load(ppuActivePtr);
  const activePpu1 = v128.load(ppuActivePtr + 16);
  const activePpu2 = v128.load(ppuActivePtr + 32);

  // Sum active PPU slots across the 3 vectors using integer lanes -> exact small integers
  const vZero = i32x4.splat(0);
  const vOne  = i32x4.splat(1);
  const a0 = i32x4.relaxed_laneselect(vOne, vZero, i32x4.ne(activePpu0, vZero));
  const a1 = i32x4.relaxed_laneselect(vOne, vZero, i32x4.ne(activePpu1, vZero));
  const a2 = i32x4.relaxed_laneselect(vOne, vZero, i32x4.ne(activePpu2, vZero));
  const sumActive = i32x4.add(i32x4.add(a0, a1), a2);

  const ppuSum: i32 =
    i32x4.extract_lane(sumActive, 0) +
    i32x4.extract_lane(sumActive, 1) +
    i32x4.extract_lane(sumActive, 2) +
    i32x4.extract_lane(sumActive, 3);

  // Exact integer inputs to f32x4.relaxed_madd (values <= 32, well within 24-bit mantissa)
  const metrics = f32x4(
    <f32>execUnitsCount,
    <f32>stalledUnitsCount,
    <f32>ppuSum,
    1.0
  );
  const weights = f32x4(3.0, 2.0, 5.0, 1.0);
  const bias    = f32x4(1.0, 0.0, 2.0, 0.0);
  const weighted = f32x4.relaxed_madd(metrics, weights, bias);

  const s0 = <i32>f32x4.extract_lane(weighted, 0);
  const s1 = <i32>f32x4.extract_lane(weighted, 1);
  const s2 = <i32>f32x4.extract_lane(weighted, 2);
  const s3 = <i32>f32x4.extract_lane(weighted, 3);
  return <u64>(s0 + s1 + s2 + s3);
}
