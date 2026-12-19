// CDC 6600 Thornton Scoreboard + 10-PPU Barrel Benchmark Entry Point
import "./abort";

import {
  NUM_X_REGS,
  NUM_A_REGS,
  NUM_B_REGS,
  PPU_COUNT,
  MASK_60,
  xRegPtr,
  aRegPtr,
  bRegPtr,
  cmPtr,
  cpuHalted,
  statCycles,
  statIssued,
  statRetired,
  statRawStalls,
  statWarStalls,
  statWawStalls,
  statStructStalls,
  statBranchStalls,
  statAImpliedReads,
  statAImpliedWrites,
  statPpuSteps,
  statPpuCrd,
  statPpuCwd,
  statSimdScore,
  resetCoreState,
} from "./state";

import {
  loadKernelLivermore,
  loadKernelStencilAreg,
  loadKernelWarDivide,
  loadKernelPpuExchange,
} from "./isa";

import {
  anyPpuActive,
  loadPpuExchangePrograms,
  ppuReadMem,
  MAILBOX_CM_BASE,
} from "./ppu";

import { runCoreUntilHalt } from "./core";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v + 0x9E3779B97F4A7C15 + (h << 6) + (h >>> 2);
  h ^= h >>> 30;
  h *= 0xBF58476D1CE4E5B9;
  h ^= h >>> 27;
  h *= 0x94D049BB133111EB;
  return h ^ (h >>> 31);
}

function hashCoreResults(h: u64, cmLo: i32, cmHi: i32): u64 {
  h = mix64(h, cpuHalted ? 1 : 0);
  h = mix64(h, statCycles);
  h = mix64(h, statIssued);
  h = mix64(h, statRetired);
  h = mix64(h, statRawStalls);
  h = mix64(h, statWarStalls);
  h = mix64(h, statWawStalls);
  h = mix64(h, statStructStalls);
  h = mix64(h, statBranchStalls);
  h = mix64(h, statAImpliedReads);
  h = mix64(h, statAImpliedWrites);
  h = mix64(h, statPpuSteps);
  h = mix64(h, statPpuCrd);
  h = mix64(h, statPpuCwd);
  h = mix64(h, statSimdScore);

  for (let i: i32 = 0; i < NUM_X_REGS; i++) {
    h = mix64(h, load<u64>(xRegPtr + (<usize>i << 3)) & MASK_60);
  }
  for (let i: i32 = 0; i < NUM_A_REGS; i++) {
    h = mix64(h, <u64>load<u32>(aRegPtr + (<usize>i << 2)));
  }
  for (let i: i32 = 0; i < NUM_B_REGS; i++) {
    h = mix64(h, <u64>load<u32>(bRegPtr + (<usize>i << 2)));
  }
  for (let addr: i32 = cmLo; addr < cmHi; addr++) {
    h = mix64(h, load<u64>(cmPtr + (<usize>addr << 3)) & MASK_60);
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 0xCBF29CE484222325;

  // Kernel 0: Livermore-style Scientific Vector Inner Product
  resetCoreState();
  loadKernelLivermore(cmPtr);
  runCoreUntilHalt(50000);
  if (!cpuHalted || statAImpliedReads < 144 || statAImpliedWrites < 49) {
    unreachable();
  }
  // Exact arithmetic verification of vector inner product in CM[896 + 48]
  let expectedSum: u64 = 0;
  for (let n: i32 = 0; n < 48; n++) {
    const a: u64 = <u64>((n * 17 + 13) & 0xFFFF);
    const b: u64 = <u64>(((48 - n) * 11 + 7) & 0xFFFF);
    const c: u64 = <u64>((n * 29 + 5) & 0xFFFF);
    const y: u64 = (a * b + a * c) & MASK_60;
    if ((load<u64>(cmPtr + (<usize>(896 + n) << 3)) & MASK_60) != y) {
      unreachable();
    }
    expectedSum = (expectedSum + y) & MASK_60;
  }
  if ((load<u64>(cmPtr + (<usize>(896 + 48) << 3)) & MASK_60) != expectedSum) {
    unreachable();
  }
  h = hashCoreResults(h, 896, 945);

  // Kernel 1: A-Register Side-Effect 3-Point Stencil
  resetCoreState();
  loadKernelStencilAreg(cmPtr);
  runCoreUntilHalt(50000);
  if (!cpuHalted || statAImpliedReads < 120 || statAImpliedWrites < 41) {
    unreachable();
  }
  let stencilSum: u64 = 0;
  for (let n: i32 = 0; n < 40; n++) {
    const x0: u64 = <u64>((n * 31 + 101) & 0xFFFFF);
    const x1: u64 = <u64>(((n + 1) * 31 + 101) & 0xFFFFF);
    const x2: u64 = <u64>(((n + 2) * 31 + 101) & 0xFFFFF);
    const s = (x0 + 2 * x1 + x2) & MASK_60;
    const rot = ((x1 << 3) | (x1 >> 57)) & MASK_60;
    const out = (s ^ rot) & MASK_60;
    if ((load<u64>(cmPtr + (<usize>(1200 + n) << 3)) & MASK_60) != out) {
      unreachable();
    }
    stencilSum = (stencilSum + out) & MASK_60;
  }
  if ((load<u64>(cmPtr + (<usize>(1200 + 40) << 3)) & MASK_60) != stencilSum) {
    unreachable();
  }
  h = hashCoreResults(h, 1200, 1241);

  // Kernel 2: WAR-Hazard & 29-cycle DIVIDE Dependency Chain
  resetCoreState();
  loadKernelWarDivide(cmPtr);
  runCoreUntilHalt(50000);
  if (!cpuHalted || statWarStalls == 0 || statRawStalls == 0 || statWawStalls == 0) {
    unreachable();
  }
  h = hashCoreResults(h, 1500, 1521);

  // Kernel 3: 10-PPU Barrel-and-Slot Producer-Consumer Central Memory Exchange
  resetCoreState();
  loadPpuExchangePrograms();
  loadKernelPpuExchange(cmPtr);
  runCoreUntilHalt(100000);
  if (
    !cpuHalted ||
    anyPpuActive() ||
    statPpuCwd < 40 ||
    statPpuCrd < 40 ||
    statPpuSteps < 400
  ) {
    unreachable();
  }
  for (let p: i32 = 0; p < PPU_COUNT; p++) {
    h = mix64(h, <u64>ppuReadMem(p, 44));
  }
  for (let idx: i32 = 0; idx < 5; idx++) {
    const mb = load<u64>(cmPtr + (<usize>(MAILBOX_CM_BASE + 6 + idx) << 3)) & MASK_60;
    if (mb == 0 || mb != <u64>ppuReadMem(5 + idx, 44)) {
      unreachable();
    }
  }
  h = hashCoreResults(h, 2300, 2340);

  return h;
}
