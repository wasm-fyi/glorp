// Tomasulo Out-of-Order Superscalar Core Benchmark Entry Point
import "./abort";
import {
  loadKernelFir,
  loadKernelSort,
  loadKernelStencil,
  loadKernelPtrChase,
} from "./isa";

import {
  NUM_REGS,
  DMEM_WORDS,
  arfPtr,
  imemPtr,
  dmemPtr,
  statCycles,
  statRetired,
  statMispredicts,
  statBranches,
  statFwdHits,
  statCdbBroadcasts,
  statRobStalls,
  statRsStalls,
  halted,
  resetCoreState,
} from "./state";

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

function hashCoreResults(h: u64, memLo: i32, memHi: i32): u64 {
  h = mix64(h, halted ? 1 : 0);
  h = mix64(h, statCycles);
  h = mix64(h, statRetired);
  h = mix64(h, statMispredicts);
  h = mix64(h, statBranches);
  h = mix64(h, statFwdHits);
  h = mix64(h, statCdbBroadcasts);
  h = mix64(h, statRobStalls);
  h = mix64(h, statRsStalls);

  // Hash all 32 architectural registers
  for (let r = 0; r < NUM_REGS; r++) {
    const val = load<u32>(arfPtr + (<usize>r << 2));
    h = mix64(h, <u64>val);
  }

  // Hash touched data memory region
  for (let i = memLo; i < memHi && i < DMEM_WORDS; i++) {
    const val = load<u32>(dmemPtr + (<usize>i << 2));
    h = mix64(h, <u64>val);
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 0xCBF29CE484222325;

  // Kernel 0: 8-tap FIR filter with WAW/WAR register renaming & LSQ forwarding
  resetCoreState();
  loadKernelFir(imemPtr, dmemPtr);
  runCoreUntilHalt(100000);
  if (!halted || statFwdHits == 0) unreachable();
  h = hashCoreResults(h, 512, 672);

  // Kernel 1: Branch-heavy Insertion Sort with speculative mispredict flushes
  resetCoreState();
  loadKernelSort(imemPtr, dmemPtr);
  runCoreUntilHalt(200000);
  if (!halted || statMispredicts == 0) unreachable();
  // Sanity verify sorted order in dmem[64..127]
  for (let i = 64; i < 127; i++) {
    const a = load<i32>(dmemPtr + (<usize>i << 2));
    const b = load<i32>(dmemPtr + (<usize>(i + 1) << 2));
    if (a > b) unreachable();
  }
  h = hashCoreResults(h, 64, 128);

  // Kernel 2: Interleaved DIV/MUL/ALU/MEM latency-hiding stencil
  resetCoreState();
  loadKernelStencil(imemPtr, dmemPtr);
  runCoreUntilHalt(100000);
  if (!halted || statFwdHits == 0) unreachable();
  h = hashCoreResults(h, 128, 240);

  // Kernel 3: Cyclic linked-list pointer chasing + conditional folding
  resetCoreState();
  loadKernelPtrChase(imemPtr, dmemPtr);
  runCoreUntilHalt(100000);
  if (!halted) unreachable();
  h = hashCoreResults(h, 320, 448);

  return h;
}
