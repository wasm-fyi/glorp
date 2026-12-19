// Static memory arenas for Silo OCC record table, worker read/write sets,
// and epoch-based reclamation log.

export const NUM_RECORDS: i32 = 4096;
export const RECORD_BYTES: i32 = 32;
// Record layout (32 bytes):
//   0.. 7 : tid (u64) [epoch:24 | seq:38 | lock_bit:1 | absent_bit:1]
//   8..15 : balance (i64)
//  16..23 : payload_lo (u64)
//  24..31 : payload_hi (u64)

export const LOCK_BIT: u64 = 1 << 1;
export const ABSENT_BIT: u64 = 1;
export const TID_SEQ_STEP: u64 = 4;
export const EPOCH_SHIFT: u64 = 40;
export const EPOCH_MASK: u64 = (<u64>0xFFFFFF) << 40;

export const NUM_WORKERS: i32 = 8;
export const MAX_READ_SET: i32 = 32;
export const MAX_WRITE_SET: i32 = 16;
export const MAX_RETIRE_SLOTS: i32 = 4096;

// Table of 4096 records = 131,072 bytes
export const TABLE_PTR: usize = memory.data(4096 * 32);

// Per-worker ReadSet: 8 * 32 * 16 bytes = 4096 bytes
// Entry: [recIdx: u32, pad: u32, observedTid: u64]
export const READ_SET_PTR: usize = memory.data(8 * 32 * 16);
export const READ_COUNT_PTR: usize = memory.data(8 * 4);

// Per-worker WriteSet: 8 * 16 * 32 bytes = 4096 bytes
// Entry: [recIdx: u32, locked: u32, newBalance: i64, newPayloadLo: u64, newPayloadHi: u64]
export const WRITE_SET_PTR: usize = memory.data(8 * 16 * 32);
export const WRITE_COUNT_PTR: usize = memory.data(8 * 4);

// Per-worker metadata
export const WORKER_ACTIVE_PTR: usize = memory.data(8 * 4);
export const WORKER_EPOCH_PTR: usize = memory.data(8 * 8);
export const WORKER_LAST_TID_PTR: usize = memory.data(8 * 8);
export const WORKER_LOCK_OWNER_PTR: usize = memory.data(4096 * 4); // -1 = unlocked, 0..7 = owner

// Scratch arrays for SIMD batch validation (32 * u32)
export const SIMD_OBS_LO_PTR: usize = memory.data(32 * 4);
export const SIMD_OBS_HI_PTR: usize = memory.data(32 * 4);
export const SIMD_CUR_LO_PTR: usize = memory.data(32 * 4);
export const SIMD_CUR_HI_PTR: usize = memory.data(32 * 4);

// Epoch Retire Queue (ring buffer of 4096 retired record snapshots)
// Entry (16 bytes): [retireEpoch: u64, recIdx: u32, checksum: u32]
export const RETIRE_LOG_PTR: usize = memory.data(4096 * 16);

export var gGlobalEpoch: u64 = 1;
export var gSafeEpoch: u64 = 0;
export var gRetireHead: i32 = 0;
export var gRetireTail: i32 = 0;
export var gCommits: u32 = 0;
export var gAbortsLock: u32 = 0;
export var gAbortsReadVal: u32 = 0;
export var gReclaimedNodes: u32 = 0;
export var gReclaimedChecksum: u64 = 0;

export function setGlobalEpoch(e: u64): void { gGlobalEpoch = e; }
export function setSafeEpoch(e: u64): void { gSafeEpoch = e; }
export function setRetireHead(v: i32): void { gRetireHead = v; }
export function setRetireTail(v: i32): void { gRetireTail = v; }
export function incCommits(): void { gCommits++; }
export function incAbortsLock(): void { gAbortsLock++; }
export function incAbortsReadVal(): void { gAbortsReadVal++; }
export function addReclaimed(cnt: u32, csum: u64): void {
  gReclaimedNodes += cnt;
  gReclaimedChecksum ^= csum;
}

export function arenaReset(): void {
  memory.fill(TABLE_PTR, 0, 4096 * 32);
  memory.fill(READ_COUNT_PTR, 0, 8 * 4);
  memory.fill(WRITE_COUNT_PTR, 0, 8 * 4);
  memory.fill(WORKER_ACTIVE_PTR, 0, 8 * 4);
  memory.fill(WORKER_EPOCH_PTR, 0, 8 * 8);
  memory.fill(WORKER_LAST_TID_PTR, 0, 8 * 8);
  memory.fill(WORKER_LOCK_OWNER_PTR, 0xFF, 4096 * 4); // -1 = unlocked
  memory.fill(RETIRE_LOG_PTR, 0, 4096 * 16);

  gGlobalEpoch = 1;
  gSafeEpoch = 0;
  gRetireHead = 0;
  gRetireTail = 0;
  gCommits = 0;
  gAbortsLock = 0;
  gAbortsReadVal = 0;
  gReclaimedNodes = 0;
  gReclaimedChecksum = 0;
}
