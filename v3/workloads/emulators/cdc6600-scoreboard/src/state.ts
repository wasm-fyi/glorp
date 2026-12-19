// CDC 6600 Architectural & Scoreboard State (16-byte aligned static buffers)

export const MASK_60: u64 = 0x0FFFFFFFFFFFFFFF;
export const SIGN_60: u64 = 0x0800000000000000;
export const MASK_18: u32 = 0x3FFFF;
export const SIGN_18: u32 = 0x20000;
export const MASK_12: u32 = 0xFFF;

export const NUM_X_REGS: i32 = 8;
export const NUM_A_REGS: i32 = 8;
export const NUM_B_REGS: i32 = 8;
export const NUM_REGS: i32 = 24;
export const REG_SLOTS: i32 = 32; // Padded to 32 for SIMD

// Unified architectural register IDs in scoreboard tables
export const REG_X_BASE: i32 = 0;  // 0..7   = X0..X7
export const REG_A_BASE: i32 = 8;  // 8..15  = A0..A7
export const REG_B_BASE: i32 = 16; // 16..23 = B0..B7 (B0 is hardwired 0)

// Thornton's 10 Functional Units (padded to 12 = 3 x i32x4 lanes)
export const UNIT_BRANCH: i32 = 0;
export const UNIT_BOOL: i32   = 1;
export const UNIT_SHIFT: i32  = 2;
export const UNIT_LADD: i32   = 3;
export const UNIT_FADD: i32   = 4;
export const UNIT_MUL1: i32   = 5;
export const UNIT_MUL2: i32   = 6;
export const UNIT_DIV: i32    = 7;
export const UNIT_INC1: i32   = 8;
export const UNIT_INC2: i32   = 9;
export const UNIT_COUNT: i32  = 10;
export const UNIT_SLOTS: i32  = 12;

// Scoreboard unit pipeline stages
export const STAGE_FREE: i32       = 0;
export const STAGE_READ_WAIT: i32  = 1;
export const STAGE_EXEC: i32       = 2;
export const STAGE_WRITE_WAIT: i32 = 3;

// Central Memory: 4096 x 60-bit words (stored as u64)
export const CM_WORDS: i32 = 4096;

// 10 Peripheral Processing Units (PPUs)
export const PPU_COUNT: i32 = 10;
export const PPU_SLOTS: i32 = 12;
export const PPU_MEM_WORDS: i32 = 512; // 512 x 12-bit words per PPU

// Architectural Register Files
export const xRegPtr: usize = memory.data(64, 16); // 8 x u64
export const aRegPtr: usize = memory.data(32, 16); // 8 x u32
export const bRegPtr: usize = memory.data(32, 16); // 8 x u32

// Register Result Status Table: Result[reg] = producing unit (0..9) or -1
export const resultUnitPtr: usize = memory.data(128, 16); // 32 x i32

// Scoreboard Functional Unit Table (SOA, 12 slots x 4B = 48B)
export const unitBusyPtr: usize      = memory.data(48, 16);
export const unitStagePtr: usize     = memory.data(48, 16);
export const unitOpPtr: usize        = memory.data(48, 16);
export const unitFiPtr: usize        = memory.data(48, 16);
export const unitFi2Ptr: usize       = memory.data(48, 16); // Secondary dest (X1..X5 on A1..A5 load)
export const unitFjPtr: usize        = memory.data(48, 16);
export const unitFkPtr: usize        = memory.data(48, 16);
export const unitQjPtr: usize        = memory.data(48, 16);
export const unitQkPtr: usize        = memory.data(48, 16);
export const unitRjPtr: usize        = memory.data(48, 16);
export const unitRkPtr: usize        = memory.data(48, 16);
export const unitRemCyclesPtr: usize = memory.data(48, 16);
export const unitImmPtr: usize       = memory.data(48, 16);
export const unitPcPtr: usize        = memory.data(48, 16);
export const unitAuxPtr: usize       = memory.data(48, 16); // Side-effect mode: 0=none, 1=read X, 2=store X

// Unit latched operands & computed results (12 slots x 8B = 96B)
export const unitOpJPtr: usize  = memory.data(96, 16);
export const unitOpKPtr: usize  = memory.data(96, 16);
export const unitResPtr: usize  = memory.data(96, 16);
export const unitRes2Ptr: usize = memory.data(96, 16);

// Constant unit ID vector table [0, 1, ..., 11] for SIMD comparisons
export const unitIdVecPtr: usize = memory.data(48, 16);

// Central Memory (4096 x u64 = 32768 B)
export const cmPtr: usize = memory.data(32768, 16);

// 10 PPU State (12 slots padded for SIMD)
export const ppuActivePtr: usize = memory.data(48, 16);
export const ppuPcPtr: usize     = memory.data(48, 16);
export const ppuAccPtr: usize    = memory.data(48, 16);
export const ppuQPtr: usize      = memory.data(48, 16);
export const ppuDelayPtr: usize  = memory.data(48, 16);

// PPU Private 12-bit Memory: 12 x 512 x u16 = 12288 B
export const ppuMemPtr: usize = memory.data(12288, 16);

// Scalar CPU & Telemetry State
export let cpuPc: i32 = 0; // Parcel index (2 x 30-bit parcels per 60-bit CM word)
export let cpuHalted: bool = false;
export let branchPending: bool = false;
export let barrelSlot: i32 = 0;

export let statCycles: u64 = 0;
export let statIssued: u64 = 0;
export let statRetired: u64 = 0;
export let statRawStalls: u64 = 0;
export let statWarStalls: u64 = 0;
export let statWawStalls: u64 = 0;
export let statStructStalls: u64 = 0;
export let statBranchStalls: u64 = 0;
export let statAImpliedReads: u64 = 0;
export let statAImpliedWrites: u64 = 0;
export let statPpuSteps: u64 = 0;
export let statPpuCrd: u64 = 0;
export let statPpuCwd: u64 = 0;
export let statSimdScore: u64 = 0;

export function setCpuPc(pc: i32): void {
  cpuPc = pc;
}

export function setCpuHalted(v: bool): void {
  cpuHalted = v;
}

export function setBranchPending(v: bool): void {
  branchPending = v;
}

export function setBarrelSlot(s: i32): void {
  barrelSlot = s;
}

export function addStatCycles(v: u64): void { statCycles += v; }
export function addStatIssued(v: u64): void { statIssued += v; }
export function addStatRetired(v: u64): void { statRetired += v; }
export function addStatRawStalls(v: u64): void { statRawStalls += v; }
export function addStatWarStalls(v: u64): void { statWarStalls += v; }
export function addStatWawStalls(v: u64): void { statWawStalls += v; }
export function addStatStructStalls(v: u64): void { statStructStalls += v; }
export function addStatBranchStalls(v: u64): void { statBranchStalls += v; }
export function addStatAImpliedReads(v: u64): void { statAImpliedReads += v; }
export function addStatAImpliedWrites(v: u64): void { statAImpliedWrites += v; }
export function addStatPpuSteps(v: u64): void { statPpuSteps += v; }
export function addStatPpuCrd(v: u64): void { statPpuCrd += v; }
export function addStatPpuCwd(v: u64): void { statPpuCwd += v; }
export function addStatSimdScore(v: u64): void { statSimdScore += v; }

export function resetCoreState(): void {
  memory.fill(xRegPtr, 0, 64);
  memory.fill(aRegPtr, 0, 32);
  memory.fill(bRegPtr, 0, 32);
  memory.fill(cmPtr, 0, 32768);

  memory.fill(unitBusyPtr, 0, 48);
  memory.fill(unitStagePtr, 0, 48);
  memory.fill(unitOpPtr, 0, 48);
  memory.fill(unitRjPtr, 0, 48);
  memory.fill(unitRkPtr, 0, 48);
  memory.fill(unitRemCyclesPtr, 0, 48);
  memory.fill(unitImmPtr, 0, 48);
  memory.fill(unitPcPtr, 0, 48);
  memory.fill(unitAuxPtr, 0, 48);
  memory.fill(unitOpJPtr, 0, 96);
  memory.fill(unitOpKPtr, 0, 96);
  memory.fill(unitResPtr, 0, 96);
  memory.fill(unitRes2Ptr, 0, 96);

  for (let r: i32 = 0; r < REG_SLOTS; r++) {
    store<i32>(resultUnitPtr + (<usize>r << 2), -1);
  }
  for (let u: i32 = 0; u < UNIT_SLOTS; u++) {
    const off: usize = <usize>u << 2;
    store<i32>(unitIdVecPtr + off, u);
    store<i32>(unitFiPtr + off, -1);
    store<i32>(unitFi2Ptr + off, -1);
    store<i32>(unitFjPtr + off, -1);
    store<i32>(unitFkPtr + off, -1);
    store<i32>(unitQjPtr + off, -1);
    store<i32>(unitQkPtr + off, -1);
  }

  memory.fill(ppuActivePtr, 0, 48);
  memory.fill(ppuPcPtr, 0, 48);
  memory.fill(ppuAccPtr, 0, 48);
  memory.fill(ppuQPtr, 0, 48);
  memory.fill(ppuDelayPtr, 0, 48);
  memory.fill(ppuMemPtr, 0, 12288);

  cpuPc = 0;
  cpuHalted = false;
  branchPending = false;
  barrelSlot = 0;

  statCycles = 0;
  statIssued = 0;
  statRetired = 0;
  statRawStalls = 0;
  statWarStalls = 0;
  statWawStalls = 0;
  statStructStalls = 0;
  statBranchStalls = 0;
  statAImpliedReads = 0;
  statAImpliedWrites = 0;
  statPpuSteps = 0;
  statPpuCrd = 0;
  statPpuCwd = 0;
  statSimdScore = 0;
}

@inline
export function readReg60(regId: i32): u64 {
  if (regId < 0) return 0;
  if (regId < 8) {
    return load<u64>(xRegPtr + (<usize>regId << 3)) & MASK_60;
  }
  if (regId < 16) {
    return <u64>(load<u32>(aRegPtr + (<usize>(regId - 8) << 2)) & MASK_18);
  }
  const bIdx = regId - 16;
  if (bIdx == 0) return 0;
  return <u64>(load<u32>(bRegPtr + (<usize>bIdx << 2)) & MASK_18);
}

@inline
export function writeReg60(regId: i32, val: u64): void {
  if (regId < 0) return;
  if (regId < 8) {
    store<u64>(xRegPtr + (<usize>regId << 3), val & MASK_60);
    return;
  }
  if (regId < 16) {
    store<u32>(aRegPtr + (<usize>(regId - 8) << 2), <u32>val & MASK_18);
    return;
  }
  const bIdx = regId - 16;
  if (bIdx != 0) {
    store<u32>(bRegPtr + (<usize>bIdx << 2), <u32>val & MASK_18);
  }
}
