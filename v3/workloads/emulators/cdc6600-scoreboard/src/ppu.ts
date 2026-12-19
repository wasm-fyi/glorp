// CDC 6600 10 Peripheral Processing Units (PPUs) & Barrel-and-Slot Ring

import {
  MASK_60,
  MASK_18,
  MASK_12,
  PPU_COUNT,
  PPU_MEM_WORDS,
  cmPtr,
  ppuActivePtr,
  ppuPcPtr,
  ppuAccPtr,
  ppuQPtr,
  ppuDelayPtr,
  ppuMemPtr,
  barrelSlot,
  setBarrelSlot,
  addStatPpuSteps,
  addStatPpuCrd,
  addStatPpuCwd,
} from "./state";

import { simdBarrelNextSlot } from "./scoreboard_simd";

// PPU 12-bit Opcodes: [11..6] op | [5..0] d
export const PPU_PSN: i32 = 0x00; // Pass / No-op
export const PPU_HLT: i32 = 0x01; // Halt PPU
export const PPU_LDN: i32 = 0x02; // A = d (6-bit immediate)
export const PPU_LDC: i32 = 0x03; // A = mem[P++] (12-bit constant)
export const PPU_LDD: i32 = 0x04; // A = mem[d]
export const PPU_STD: i32 = 0x05; // mem[d] = A & 0xFFF
export const PPU_LDI: i32 = 0x06; // A = mem[mem[d] & 0x1FF]
export const PPU_STI: i32 = 0x07; // mem[mem[d] & 0x1FF] = A & 0xFFF
export const PPU_ADN: i32 = 0x08; // A = (A + d) & 0x3FFFF
export const PPU_ADD: i32 = 0x09; // A = (A + mem[d]) & 0x3FFFF
export const PPU_SBD: i32 = 0x0A; // A = (A - mem[d]) & 0x3FFFF
export const PPU_SHN: i32 = 0x0B; // Shift A (d < 32: << d, else >> (64 - d))
export const PPU_AOM: i32 = 0x0C; // mem[d] = (mem[d] + 1) & 0xFFF; A = mem[d]
export const PPU_UJP: i32 = 0x0D; // P = (P + sext6(d)) & 0x1FF
export const PPU_ZJN: i32 = 0x0E; // if (A == 0) P = (P + sext6(d)) & 0x1FF
export const PPU_NJN: i32 = 0x0F; // if (A != 0) P = (P + sext6(d)) & 0x1FF
export const PPU_CRD: i32 = 0x10; // Central Read CM[A & 0xFFF] -> 5 x 12-bit words at mem[d..d+4]
export const PPU_CWD: i32 = 0x11; // Central Write 5 x 12-bit words mem[d..d+4] -> CM[A & 0xFFF]
export const PPU_EXN: i32 = 0x12; // Exchange/Mailbox write CM[3000 + d] = A
export const PPU_EXR: i32 = 0x13; // Exchange/Mailbox read A = CM[3000 + d] & 0x3FFFF
export const PPU_XOR: i32 = 0x14; // A = (A ^ mem[d]) & 0x3FFFF

export const MAILBOX_CM_BASE: i32 = 3000;

@inline
export function encodePpuInstr(op: i32, d: i32): u16 {
  return <u16>(((op & 0x3F) << 6) | (d & 0x3F));
}

@inline
export function ppuReadMem(ppuId: i32, addr: i32): u32 {
  const idx = ((<usize>ppuId << 9) + <usize>(addr & 511)) << 1;
  return <u32>load<u16>(ppuMemPtr + idx) & MASK_12;
}

@inline
export function ppuWriteMem(ppuId: i32, addr: i32, val: u32): void {
  const idx = ((<usize>ppuId << 9) + <usize>(addr & 511)) << 1;
  store<u16>(ppuMemPtr + idx, <u16>(val & MASK_12));
}

@inline
function sext6(d: i32): i32 {
  return (d & 0x20) != 0 ? (d - 64) : d;
}

export function anyPpuActive(): bool {
  for (let p: i32 = 0; p < PPU_COUNT; p++) {
    if (load<i32>(ppuActivePtr + (<usize>p << 2)) != 0) return true;
  }
  return false;
}

function stepSinglePpu(p: i32): void {
  const off: usize = <usize>p << 2;
  if (load<i32>(ppuActivePtr + off) == 0) return;

  const delay = load<i32>(ppuDelayPtr + off);
  if (delay > 0) {
    store<i32>(ppuDelayPtr + off, delay - 1);
    return;
  }

  let pc = load<i32>(ppuPcPtr + off) & 511;
  let acc = <u32>load<i32>(ppuAccPtr + off) & MASK_18;
  const instr = <i32>ppuReadMem(p, pc);
  pc = (pc + 1) & 511;

  const op = (instr >> 6) & 0x3F;
  const d = instr & 0x3F;
  addStatPpuSteps(1);

  if (op == PPU_PSN) {
    // No-op
  } else if (op == PPU_HLT) {
    store<i32>(ppuActivePtr + off, 0);
  } else if (op == PPU_LDN) {
    acc = <u32>d;
  } else if (op == PPU_LDC) {
    acc = ppuReadMem(p, pc);
    pc = (pc + 1) & 511;
  } else if (op == PPU_LDD) {
    acc = ppuReadMem(p, d);
  } else if (op == PPU_STD) {
    ppuWriteMem(p, d, acc);
  } else if (op == PPU_LDI) {
    const ptr = <i32>ppuReadMem(p, d);
    acc = ppuReadMem(p, ptr);
  } else if (op == PPU_STI) {
    const ptr = <i32>ppuReadMem(p, d);
    ppuWriteMem(p, ptr, acc);
  } else if (op == PPU_ADN) {
    acc = (acc + <u32>d) & MASK_18;
  } else if (op == PPU_ADD) {
    acc = (acc + ppuReadMem(p, d)) & MASK_18;
  } else if (op == PPU_SBD) {
    acc = (acc - ppuReadMem(p, d)) & MASK_18;
  } else if (op == PPU_SHN) {
    if (d < 32) {
      acc = (acc << d) & MASK_18;
    } else {
      acc = (acc >> (64 - d)) & MASK_18;
    }
  } else if (op == PPU_AOM) {
    const nv = (ppuReadMem(p, d) + 1) & MASK_12;
    ppuWriteMem(p, d, nv);
    acc = nv;
  } else if (op == PPU_UJP) {
    pc = (pc + sext6(d) - 1) & 511;
  } else if (op == PPU_ZJN) {
    if (acc == 0) {
      pc = (pc + sext6(d) - 1) & 511;
    }
  } else if (op == PPU_NJN) {
    if (acc != 0) {
      pc = (pc + sext6(d) - 1) & 511;
    }
  } else if (op == PPU_CRD) {
    const cmAddr = <i32>(acc & 0xFFF);
    const word = load<u64>(cmPtr + (<usize>cmAddr << 3)) & MASK_60;
    for (let k: i32 = 0; k < 5; k++) {
      const shift = (4 - k) * 12;
      ppuWriteMem(p, d + k, <u32>((word >> shift) & 0xFFF));
    }
    store<i32>(ppuQPtr + off, cmAddr);
    store<i32>(ppuDelayPtr + off, 1);
    addStatPpuCrd(1);
  } else if (op == PPU_CWD) {
    const cmAddr = <i32>(acc & 0xFFF);
    let word: u64 = 0;
    for (let k: i32 = 0; k < 5; k++) {
      const parcel = <u64>ppuReadMem(p, d + k);
      const shift = (4 - k) * 12;
      word |= parcel << shift;
    }
    store<u64>(cmPtr + (<usize>cmAddr << 3), word & MASK_60);
    store<i32>(ppuQPtr + off, cmAddr);
    store<i32>(ppuDelayPtr + off, 1);
    addStatPpuCwd(1);
  } else if (op == PPU_EXN) {
    const mbAddr = MAILBOX_CM_BASE + d;
    store<u64>(cmPtr + (<usize>mbAddr << 3), <u64>(acc & MASK_18));
  } else if (op == PPU_EXR) {
    const mbAddr = MAILBOX_CM_BASE + d;
    acc = <u32>(load<u64>(cmPtr + (<usize>mbAddr << 3)) & <u64>MASK_18);
  } else if (op == PPU_XOR) {
    acc = (acc ^ ppuReadMem(p, d)) & MASK_18;
  } else {
    unreachable();
  }

  store<i32>(ppuPcPtr + off, pc);
  store<i32>(ppuAccPtr + off, <i32>acc);
}

// Advance the 10-slot PPU Barrel-and-Slot ring by `slotsPerCycle` slots
// using Relaxed-SIMD i8x16.relaxed_swizzle barrel slot permutation.
export function stepBarrelRing(slotsPerCycle: i32): void {
  let slot = barrelSlot;
  for (let s: i32 = 0; s < slotsPerCycle; s++) {
    stepSinglePpu(slot);
    slot = simdBarrelNextSlot(slot);
  }
  setBarrelSlot(slot);
}

// Load 10 PPU programs for Kernel 3 (10-PPU Barrel DMA & CM Producer-Consumer):
// Code occupies mem[0..31]; scratch/data occupies mem[32..63] (all 6-bit direct d!).
// - PPU 0..4 (Producers): Each packs 8 sets of 5x12-bit parcels in mem[32..36]
//   and writes them to CM[2200 + p*8 .. +7] via CWD, then sets mailbox CM[3000 + p] = 1.
// - PPU 5..9 (Consumers): Poll mailbox CM[3005] == 1 (set by CPU after processing),
//   read transformed CM[2300 + (p-5)*8 .. +7] via CRD into mem[32..36], and XOR/sum-reduce
//   all 5x12-bit parcels into private mem[44] as a PPU verification digest!
export function loadPpuExchangePrograms(): void {
  // PPU 0..4: Central Memory DMA Feeders
  for (let p: i32 = 0; p < 5; p++) {
    // Data scratch in private mem[32..63]:
    // mem[32..36]: 5x12-bit template parcels
    // mem[40]: loop counter (0..7)
    // mem[41]: limit (8)
    // mem[42]: CM base address (2200 + p*8)
    for (let k: i32 = 0; k < 5; k++) {
      ppuWriteMem(p, 32 + k, <u32>(((p + 1) * 73 + k * 41 + 19) & 0xFFF));
    }
    ppuWriteMem(p, 40, 0);
    ppuWriteMem(p, 41, 8);
    ppuWriteMem(p, 42, <u32>(2200 + p * 8));

    let addr: i32 = 0;
    // Loop start (PC=0):
    // 0: LDD 40 (counter)
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_LDD, 40));
    // 1: ADD 42 (A = cmBase + counter)
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_ADD, 42));
    // 2: CWD 32 (write mem[32..36] -> CM[A])
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_CWD, 32));
    // Mutate mem[32] slightly each iteration: LDD 32, ADN 17, STD 32
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_LDD, 32));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_ADN, 17));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_STD, 32));
    // Increment counter & test against limit: AOM 40, SBD 41, NJN -8
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_AOM, 40));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_SBD, 41));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_NJN, (-8) & 0x3F));
    // Done: LDN 1, EXN p (signal mailbox CM[3000+p] = 1), HLT
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_LDN, 1));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_EXN, p));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_HLT, 0));

    store<i32>(ppuActivePtr + (<usize>p << 2), 1);
    store<i32>(ppuPcPtr + (<usize>p << 2), 0);
  }

  // PPU 5..9: Central Memory DMA Consumers / Scrubbers
  for (let p: i32 = 5; p < 10; p++) {
    const idx = p - 5;
    ppuWriteMem(p, 40, 0);                    // counter
    ppuWriteMem(p, 41, 8);                    // limit
    ppuWriteMem(p, 42, <u32>(2300 + idx * 8)); // CM output base
    ppuWriteMem(p, 44, 0);                    // accumulated digest

    let addr: i32 = 0;
    // 0: EXR 5 (poll CM[3005] until CPU writes 1)
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_EXR, 5));
    // 1: ZJN -1 (spin on PC=0 if 0)
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_ZJN, (-1) & 0x3F));
    // 2: Loop: LDD 40; ADD 42; CRD 32 (read CM[A] -> mem[32..36])
    const loopPc = addr;
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_LDD, 40));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_ADD, 42));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_CRD, 32));
    // Accumulate mem[32..36] into mem[44]
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_LDD, 44));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_ADD, 32));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_XOR, 33));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_ADD, 34));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_XOR, 35));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_ADD, 36));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_STD, 44));
    // Increment counter & loop
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_AOM, 40));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_SBD, 41));
    const backOff = loopPc - addr;
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_NJN, backOff & 0x3F));
    // Signal completion mailbox CM[3006 + idx] = mem[44]
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_LDD, 44));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_EXN, 6 + idx));
    ppuWriteMem(p, addr++, encodePpuInstr(PPU_HLT, 0));

    store<i32>(ppuActivePtr + (<usize>p << 2), 1);
    store<i32>(ppuPcPtr + (<usize>p << 2), 0);
  }
}
