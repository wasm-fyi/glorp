// Static multi-arena buffers for SST index, blob slabs, and live-ratio GC map.
// All arenas use static memory.data(...) so zero heap allocations occur and
// repeated benchmark() calls in the same Wasm instance are 100% idempotent.

export const MAX_KEYS: i32 = 4096;
export const KEY_STRIDE: i32 = 16; // 16-byte keys for SIMD comparison & swizzle

export const MAX_SST_FILES: i32 = 32;
export const MAX_SST_ENTRIES: i32 = 16384;
export const SST_ENTRY_BYTES: i32 = 40;
// SST Entry layout (40 bytes):
//   0..15 : key[16]
//  16..23 : seqno (u64)
//  24..27 : value_type (u32: 0=inline, 1=blob_ref, 2=tombstone)
//  28..31 : blob_file_id (u32) or inline_val
//  32..35 : blob_offset (u32)
//  36..39 : blob_record_bytes (u32)

export const MAX_BLOB_FILES: i32 = 64;
export const BLOB_SLAB_CAP: i32 = 2 * 1024 * 1024; // 2 MiB total blob slab arena
export const BLOB_FILE_TARGET_BYTES: u32 = 48 * 1024; // 48 KiB per blob file
export const BLOB_HDR_BYTES: i32 = 32;
// Blob record header layout (32 bytes):
//   0.. 3 : magic (0x424C4F42 = "BLOB")
//   4.. 7 : payload_len (u32)
//   8..15 : seqno (u64)
//  16..23 : key_lo (u64)
//  24..27 : checksum (u32)
//  28..31 : flags (u32)

// Arena 1: SST Index Slab (16384 * 40 = 655,360 bytes) + Scratch (16384 * 40)
export const SST_ENTRIES_PTR: usize = memory.data(16384 * 40);
export const SST_SCRATCH_PTR: usize = memory.data(16384 * 40);

// SST File descriptor arrays (32 files)
export const SST_FILE_LEVEL_PTR: usize = memory.data(32 * 4);
export const SST_FILE_START_PTR: usize = memory.data(32 * 4);
export const SST_FILE_COUNT_PTR: usize = memory.data(32 * 4);
export const SST_FILE_ACTIVE_PTR: usize = memory.data(32 * 4);
export const SST_FILE_MIN_SEQ_PTR: usize = memory.data(32 * 8);
export const SST_FILE_MAX_SEQ_PTR: usize = memory.data(32 * 8);

// Arena 2: Blob Slab Arena (2 MiB)
export const BLOB_SLAB_PTR: usize = memory.data(2 * 1024 * 1024);

// Arena 3: Live-Ratio GC Map & BlobFile Metadata (64 files)
export const BLOB_META_BASE_PTR: usize = memory.data(64 * 4);
export const BLOB_META_TOTAL_PTR: usize = memory.data(64 * 4);
export const BLOB_META_GARBAGE_PTR: usize = memory.data(64 * 4);
export const BLOB_META_LIVE_PTR: usize = memory.data(64 * 4);
export const BLOB_META_TOT_REC_PTR: usize = memory.data(64 * 4);
export const BLOB_META_LIVE_REC_PTR: usize = memory.data(64 * 4);
export const BLOB_META_SEALED_PTR: usize = memory.data(64 * 4);
export const BLOB_META_RECLAIMED_PTR: usize = memory.data(64 * 4);
export const BLOB_META_GEN_PTR: usize = memory.data(64 * 4);

// Scratch buffer for constructing payloads & key lookups (4 KiB)
export const WORK_BUF_PTR: usize = memory.data(4096);
export const KEY_TMP_PTR: usize = memory.data(64);
export const MEMTABLE_PTR: usize = memory.data(1024 * 40);

// Global mutable engine state (reset in arenaReset)
export var gNextSeqno: u64 = 1;
export var gSstEntryTop: i32 = 0;
export var gNumSstFiles: i32 = 0;
export var gNumBlobFiles: i32 = 0;
export var gActiveBlobFile: i32 = -1;
export var gBlobSlabTop: u32 = 0;
export var gMemtableCount: i32 = 0;

export var gTotalCompactions: u32 = 0;
export var gTotalGcPasses: u32 = 0;
export var gTotalBlobsRewritten: u32 = 0;
export var gTotalBytesReclaimed: u64 = 0;
export var gTotalGarbageMarked: u64 = 0;

export function setNextSeqno(v: u64): void { gNextSeqno = v; }
export function allocSeqno(): u64 {
  const s = gNextSeqno;
  gNextSeqno = s + 1;
  return s;
}
export function setSstEntryTop(v: i32): void { gSstEntryTop = v; }
export function setNumSstFiles(v: i32): void { gNumSstFiles = v; }
export function setNumBlobFiles(v: i32): void { gNumBlobFiles = v; }
export function setActiveBlobFile(v: i32): void { gActiveBlobFile = v; }
export function setBlobSlabTop(v: u32): void { gBlobSlabTop = v; }
export function setMemtableCount(v: i32): void { gMemtableCount = v; }
export function incCompactions(): void { gTotalCompactions++; }
export function incGcPasses(): void { gTotalGcPasses++; }
export function addBlobsRewritten(n: u32): void { gTotalBlobsRewritten += n; }
export function addBytesReclaimed(n: u64): void { gTotalBytesReclaimed += n; }
export function addGarbageMarked(n: u64): void { gTotalGarbageMarked += n; }

export function arenaReset(): void {
  memory.fill(SST_FILE_ACTIVE_PTR, 0, 32 * 4);
  memory.fill(SST_FILE_COUNT_PTR, 0, 32 * 4);
  memory.fill(SST_FILE_LEVEL_PTR, 0, 32 * 4);
  memory.fill(BLOB_META_BASE_PTR, 0, 64 * 4);
  memory.fill(BLOB_META_TOTAL_PTR, 0, 64 * 4);
  memory.fill(BLOB_META_GARBAGE_PTR, 0, 64 * 4);
  memory.fill(BLOB_META_LIVE_PTR, 0, 64 * 4);
  memory.fill(BLOB_META_TOT_REC_PTR, 0, 64 * 4);
  memory.fill(BLOB_META_LIVE_REC_PTR, 0, 64 * 4);
  memory.fill(BLOB_META_SEALED_PTR, 0, 64 * 4);
  memory.fill(BLOB_META_RECLAIMED_PTR, 0, 64 * 4);
  memory.fill(BLOB_META_GEN_PTR, 0, 64 * 4);

  gNextSeqno = 1;
  gSstEntryTop = 0;
  gNumSstFiles = 0;
  gNumBlobFiles = 0;
  gActiveBlobFile = -1;
  gBlobSlabTop = 0;
  gMemtableCount = 0;
  gTotalCompactions = 0;
  gTotalGcPasses = 0;
  gTotalBlobsRewritten = 0;
  gTotalBytesReclaimed = 0;
  gTotalGarbageMarked = 0;
}
