// Architectural & Microarchitectural State Buffers (16-byte aligned for Wasm SIMD)

export const NUM_REGS: i32     = 32;
export const ROB_SIZE: i32     = 64;
export const ROB_MASK: i32     = 63;
export const RS_SIZE: i32      = 32; // 0..15 ALU, 16..23 MUL/DIV, 24..31 AGU/MEM
export const LQ_SIZE: i32      = 16;
export const SQ_SIZE: i32      = 16;
export const BHT_SIZE: i32     = 256;
export const BTB_SIZE: i32     = 64;
export const CDB_WIDTH: i32    = 4;
export const FETCH_WIDTH: i32  = 4;
export const COMMIT_WIDTH: i32 = 4;
export const IMEM_WORDS: i32   = 512;
export const DMEM_WORDS: i32   = 2048;

// Architectural Register File (32 x i32 = 128 B)
export const arfPtr: usize = memory.data(128, 16);
// Register Alias Table: -1 = value in ARF, >=0 = ROB index (32 x i32 = 128 B)
export const ratPtr: usize = memory.data(128, 16);
// Per-ROB RAT Snapshot for speculative branch recovery (64 x 32 x i32 = 8192 B)
export const ratSnapPtr: usize = memory.data(8192, 16);

// 64-entry Reorder Buffer (SOA layout, 16-byte aligned for Relaxed SIMD scans)
export const robValidPtr: usize      = memory.data(256, 16);
export const robReadyPtr: usize      = memory.data(256, 16);
export const robOpPtr: usize         = memory.data(256, 16);
export const robDestPtr: usize       = memory.data(256, 16);
export const robValPtr: usize        = memory.data(256, 16);
export const robPcPtr: usize         = memory.data(256, 16);
export const robAgePtr: usize        = memory.data(256, 16);
export const robPredTakenPtr: usize  = memory.data(256, 16);
export const robPredTargetPtr: usize = memory.data(256, 16);
export const robActTakenPtr: usize   = memory.data(256, 16);
export const robActTargetPtr: usize  = memory.data(256, 16);
export const robLsqIdxPtr: usize     = memory.data(256, 16);
export const robMispredPtr: usize    = memory.data(256, 16);

// 32-entry Reservation Stations (SOA layout, 16-byte aligned for Relaxed SIMD CAM wakeup)
export const rsBusyPtr: usize   = memory.data(128, 16);
export const rsIssuedPtr: usize = memory.data(128, 16);
export const rsOpPtr: usize     = memory.data(128, 16);
export const rsRobPtr: usize    = memory.data(128, 16);
export const rsAgePtr: usize    = memory.data(128, 16);
export const rsQjPtr: usize     = memory.data(128, 16); // -1 = ready, >=0 = producer ROB tag
export const rsQkPtr: usize     = memory.data(128, 16); // -1 = ready, >=0 = producer ROB tag
export const rsVjPtr: usize     = memory.data(128, 16);
export const rsVkPtr: usize     = memory.data(128, 16);
export const rsImmPtr: usize    = memory.data(128, 16);
export const rsPcPtr: usize     = memory.data(128, 16);
export const rsLatPtr: usize    = memory.data(128, 16);
export const rsLsqPtr: usize    = memory.data(128, 16);

// 16-entry Load Queue (SOA, 16-byte aligned)
export const lqValidPtr: usize     = memory.data(64, 16);
export const lqRobPtr: usize       = memory.data(64, 16);
export const lqAgePtr: usize       = memory.data(64, 16);
export const lqAddrValidPtr: usize = memory.data(64, 16);
export const lqAddrPtr: usize      = memory.data(64, 16);
export const lqDonePtr: usize      = memory.data(64, 16);
export const lqWaitLatPtr: usize   = memory.data(64, 16);
export const lqValPtr: usize       = memory.data(64, 16);

// 16-entry Store Queue (SOA, 16-byte aligned)
export const sqValidPtr: usize     = memory.data(64, 16);
export const sqRobPtr: usize       = memory.data(64, 16);
export const sqAgePtr: usize       = memory.data(64, 16);
export const sqAddrValidPtr: usize = memory.data(64, 16);
export const sqAddrPtr: usize      = memory.data(64, 16);
export const sqDataValidPtr: usize = memory.data(64, 16);
export const sqDataPtr: usize      = memory.data(64, 16);

// Branch Predictor: 256-entry 2-bit saturating BHT (bytes) + 64-entry BTB (i32)
export const bhtPtr: usize       = memory.data(256, 16);
export const btbTagPtr: usize    = memory.data(256, 16);
export const btbTargetPtr: usize = memory.data(256, 16);

// 4-wide Common Data Bus (CDB) broadcast registers
export const cdbRobPtr: usize = memory.data(16, 16);
export const cdbValPtr: usize = memory.data(16, 16);

// Guest Instruction & Data Memory
export const imemPtr: usize = memory.data(2048, 16); // 512 x u32
export const dmemPtr: usize = memory.data(8192, 16); // 2048 x i32

// Core scalar state & performance counters
export let fetchPc: i32 = 0;
export let robHead: i32 = 0;
export let robTail: i32 = 0;
export let robCount: i32 = 0;
export let nextAge: i32 = 1;
export let halted: bool = false;
export let fetchStalledHalt: bool = false;

export let statCycles: u64 = 0;
export let statRetired: u64 = 0;
export let statMispredicts: u64 = 0;
export let statBranches: u64 = 0;
export let statFwdHits: u64 = 0;
export let statCdbBroadcasts: u64 = 0;
export let statRobStalls: u64 = 0;
export let statRsStalls: u64 = 0;

export function resetCoreState(): void {
  memory.fill(arfPtr, 0, 128);
  memory.fill(ratPtr, 0xFF, 128); // -1 for all 32 regs
  memory.fill(ratSnapPtr, 0xFF, 8192);

  memory.fill(robValidPtr, 0, 256);
  memory.fill(robReadyPtr, 0, 256);
  memory.fill(robOpPtr, 0, 256);
  memory.fill(robDestPtr, 0, 256);
  memory.fill(robValPtr, 0, 256);
  memory.fill(robPcPtr, 0, 256);
  memory.fill(robAgePtr, 0, 256);
  memory.fill(robPredTakenPtr, 0, 256);
  memory.fill(robPredTargetPtr, 0, 256);
  memory.fill(robActTakenPtr, 0, 256);
  memory.fill(robActTargetPtr, 0, 256);
  memory.fill(robLsqIdxPtr, 0xFF, 256);
  memory.fill(robMispredPtr, 0, 256);

  memory.fill(rsBusyPtr, 0, 128);
  memory.fill(rsIssuedPtr, 0, 128);
  memory.fill(rsOpPtr, 0, 128);
  memory.fill(rsRobPtr, 0, 128);
  memory.fill(rsAgePtr, 0, 128);
  memory.fill(rsQjPtr, 0xFF, 128);
  memory.fill(rsQkPtr, 0xFF, 128);
  memory.fill(rsVjPtr, 0, 128);
  memory.fill(rsVkPtr, 0, 128);
  memory.fill(rsImmPtr, 0, 128);
  memory.fill(rsPcPtr, 0, 128);
  memory.fill(rsLatPtr, 0, 128);
  memory.fill(rsLsqPtr, 0xFF, 128);

  memory.fill(lqValidPtr, 0, 64);
  memory.fill(lqRobPtr, 0, 64);
  memory.fill(lqAgePtr, 0, 64);
  memory.fill(lqAddrValidPtr, 0, 64);
  memory.fill(lqAddrPtr, 0, 64);
  memory.fill(lqDonePtr, 0, 64);
  memory.fill(lqWaitLatPtr, 0, 64);
  memory.fill(lqValPtr, 0, 64);

  memory.fill(sqValidPtr, 0, 64);
  memory.fill(sqRobPtr, 0, 64);
  memory.fill(sqAgePtr, 0, 64);
  memory.fill(sqAddrValidPtr, 0, 64);
  memory.fill(sqAddrPtr, 0, 64);
  memory.fill(sqDataValidPtr, 0, 64);
  memory.fill(sqDataPtr, 0, 64);

  // Initialize BHT to weakly taken (2) and BTB tags to -1
  memory.fill(bhtPtr, 2, 256);
  memory.fill(btbTagPtr, 0xFF, 256);
  memory.fill(btbTargetPtr, 0, 256);

  memory.fill(imemPtr, 0, 2048);
  memory.fill(dmemPtr, 0, 8192);

  fetchPc = 0;
  robHead = 0;
  robTail = 0;
  robCount = 0;
  nextAge = 1;
  halted = false;
  fetchStalledHalt = false;

  statCycles = 0;
  statRetired = 0;
  statMispredicts = 0;
  statBranches = 0;
  statFwdHits = 0;
  statCdbBroadcasts = 0;
  statRobStalls = 0;
  statRsStalls = 0;
}
