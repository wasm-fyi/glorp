import "./abort";
import {
  RAM_SIZE,
  VLEN_BYTES,
  NUM_VREGS,
  vregPtr,
  ramPtr,
  halted,
  statInstrs,
  statVecOps,
  statLmulStripes,
  statReductions,
  statTailAgnosticFills,
  statMaskSkipped,
  statMemVecBytes,
  resetState,
  getX,
  ramLoad32,
  ramLoad16,
  ramLoad8,
} from "./state";
import { stepRvv } from "./rvv_isa";
import {
  loadDotProductProgram,
  loadByteGatherAndMaskProgram,
  loadFractionalWideningProgram,
} from "./programs";

@inline
function fnvMix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function hashRange(h: u64, ptr: usize, len: u32): u64 {
  for (let i: u32 = 0; i < len; i += 8) {
    h = fnvMix64(h, load<u64>(ptr + <usize>i));
  }
  return h;
}

function runUntilHalt(maxSteps: u32): void {
  let steps: u32 = 0;
  while (!halted && steps < maxSteps) {
    stepRvv();
    steps++;
  }
  if (!halted) unreachable();
}

export function benchmark(): u64 {
  resetState();
  let h: u64 = 14695981039346656037;

  // 1. LMUL=4 strip-mined dot product & AXPY
  let expectedDot = loadDotProductProgram();
  runUntilHalt(5000);
  let actualDot = <i32>ramLoad32(0x1C00);
  if (actualDot != expectedDot) unreachable();
  h = fnvMix64(h, <u64><u32>actualDot);
  h = hashRange(h, ramPtr + 0x1800, 128 * 4);
  h = hashRange(h, vregPtr, NUM_VREGS * VLEN_BYTES);

  // 2. SEW=8 vrgather + SEW=32 masked merge + vcpop/vfirst
  let expectedPop = loadByteGatherAndMaskProgram();
  runUntilHalt(5000);
  if (getX(20) != expectedPop || getX(21) != 0) unreachable();
  // Verify vta=1 filled tail bytes [13..31] of v4 with 0xFF
  if (load<u8>(vregPtr + (4 * 32) + 13) != 0xFF) unreachable();
  // Verify masked elements in output [0x2500..]
  if (<i32>ramLoad32(0x2500) != 107) unreachable(); // 100 + 7
  if (<i32>ramLoad32(0x2500 + 6 * 4) != 0) unreachable(); // undisturbed (masked off)
  h = fnvMix64(h, <u64>ramLoad8(0x2200));
  h = hashRange(h, ramPtr + 0x2200, 16);
  h = hashRange(h, ramPtr + 0x2500, 64);

  // 3. Fractional LMUL=1/2 widening/narrowing + strided/indexed memory
  loadFractionalWideningProgram();
  runUntilHalt(5000);
  h = fnvMix64(h, <u64>ramLoad16(0x3200));
  h = hashRange(h, ramPtr + 0x3200, 128);
  h = hashRange(h, ramPtr + 0x3600, 128);

  // Verify rich RVV 1.0 execution invariants
  if (
    statInstrs == 0 ||
    statVecOps == 0 ||
    statLmulStripes == 0 ||
    statReductions == 0 ||
    statTailAgnosticFills == 0 ||
    statMaskSkipped == 0 ||
    statMemVecBytes == 0
  ) {
    unreachable();
  }

  h = fnvMix64(h, statInstrs);
  h = fnvMix64(h, statVecOps);
  h = fnvMix64(h, statLmulStripes);
  h = fnvMix64(h, statReductions);
  h = fnvMix64(h, statTailAgnosticFills);
  h = fnvMix64(h, statMaskSkipped);
  h = fnvMix64(h, statMemVecBytes);
  return h;
}
