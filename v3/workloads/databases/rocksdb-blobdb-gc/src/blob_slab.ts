import {
  BLOB_FILE_TARGET_BYTES,
  BLOB_HDR_BYTES,
  BLOB_META_BASE_PTR,
  BLOB_META_GARBAGE_PTR,
  BLOB_META_GEN_PTR,
  BLOB_META_LIVE_PTR,
  BLOB_META_LIVE_REC_PTR,
  BLOB_META_RECLAIMED_PTR,
  BLOB_META_SEALED_PTR,
  BLOB_META_TOTAL_PTR,
  BLOB_META_TOT_REC_PTR,
  BLOB_SLAB_CAP,
  BLOB_SLAB_PTR,
  MAX_BLOB_FILES,
  addGarbageMarked,
  gActiveBlobFile,
  gBlobSlabTop,
  gNumBlobFiles,
  setActiveBlobFile,
  setBlobSlabTop,
  setNumBlobFiles,
} from "./arena";
import { simdBlobChecksum } from "./simd_ops";

export const BLOB_MAGIC: u32 = 0x424C4F42; // "BLOB"

@inline
export function metaGet(ptr: usize, idx: i32): u32 {
  return load<u32>(ptr + <usize>(idx << 2));
}

@inline
export function metaSet(ptr: usize, idx: i32, val: u32): void {
  store<u32>(ptr + <usize>(idx << 2), val);
}

export function blobCreateNewFile(generation: u32): i32 {
  if (gNumBlobFiles >= MAX_BLOB_FILES) {
    // Reuse a reclaimed slot if available!
    for (let i: i32 = 0; i < MAX_BLOB_FILES; i++) {
      if (metaGet(BLOB_META_RECLAIMED_PTR, i) != 0) {
        metaSet(BLOB_META_BASE_PTR, i, gBlobSlabTop);
        metaSet(BLOB_META_TOTAL_PTR, i, 0);
        metaSet(BLOB_META_GARBAGE_PTR, i, 0);
        metaSet(BLOB_META_LIVE_PTR, i, 0);
        metaSet(BLOB_META_TOT_REC_PTR, i, 0);
        metaSet(BLOB_META_LIVE_REC_PTR, i, 0);
        metaSet(BLOB_META_SEALED_PTR, i, 0);
        metaSet(BLOB_META_RECLAIMED_PTR, i, 0);
        metaSet(BLOB_META_GEN_PTR, i, generation);
        setActiveBlobFile(i);
        return i;
      }
    }
    unreachable();
  }

  const id = gNumBlobFiles;
  setNumBlobFiles(id + 1);
  metaSet(BLOB_META_BASE_PTR, id, gBlobSlabTop);
  metaSet(BLOB_META_TOTAL_PTR, id, 0);
  metaSet(BLOB_META_GARBAGE_PTR, id, 0);
  metaSet(BLOB_META_LIVE_PTR, id, 0);
  metaSet(BLOB_META_TOT_REC_PTR, id, 0);
  metaSet(BLOB_META_LIVE_REC_PTR, id, 0);
  metaSet(BLOB_META_SEALED_PTR, id, 0);
  metaSet(BLOB_META_RECLAIMED_PTR, id, 0);
  metaSet(BLOB_META_GEN_PTR, id, generation);
  setActiveBlobFile(id);
  return id;
}

export function blobSealActive(): void {
  if (gActiveBlobFile >= 0) {
    metaSet(BLOB_META_SEALED_PTR, gActiveBlobFile, 1);
    setActiveBlobFile(-1);
  }
}

/**
 * Appends a blob record into the active BlobFile slab (rotating to a new file
 * when BLOB_FILE_TARGET_BYTES is reached). Returns packed (fileId, offsetInSlab, totalRecBytes).
 */
export function blobAppend(
  keyPtr: usize,
  seqno: u64,
  payloadPtr: usize,
  payloadLen: u32,
  generation: u32
): u64 {
  const recBytes: u32 = <u32>BLOB_HDR_BYTES + payloadLen;

  if (
    gActiveBlobFile < 0 ||
    metaGet(BLOB_META_TOTAL_PTR, gActiveBlobFile) + recBytes > BLOB_FILE_TARGET_BYTES
  ) {
    blobSealActive();
    blobCreateNewFile(generation);
  }

  const fileId = gActiveBlobFile;
  if (gBlobSlabTop + recBytes > <u32>BLOB_SLAB_CAP) {
    unreachable();
  }

  const slabOff = gBlobSlabTop;
  const dst = BLOB_SLAB_PTR + <usize>slabOff;
  const csum = simdBlobChecksum(payloadPtr, <i32>payloadLen);

  store<u32>(dst + 0, BLOB_MAGIC);
  store<u32>(dst + 4, payloadLen);
  store<u64>(dst + 8, seqno);
  store<u64>(dst + 16, load<u64>(keyPtr));
  store<u32>(dst + 24, csum);
  store<u32>(dst + 28, generation);

  memory.copy(dst + <usize>BLOB_HDR_BYTES, payloadPtr, <usize>payloadLen);

  setBlobSlabTop(slabOff + recBytes);
  metaSet(BLOB_META_TOTAL_PTR, fileId, metaGet(BLOB_META_TOTAL_PTR, fileId) + recBytes);
  metaSet(BLOB_META_LIVE_PTR, fileId, metaGet(BLOB_META_LIVE_PTR, fileId) + recBytes);
  metaSet(BLOB_META_TOT_REC_PTR, fileId, metaGet(BLOB_META_TOT_REC_PTR, fileId) + 1);
  metaSet(BLOB_META_LIVE_REC_PTR, fileId, metaGet(BLOB_META_LIVE_REC_PTR, fileId) + 1);

  return (<u64>fileId << 32) | <u64>slabOff;
}

/**
 * Called during SST compaction whenever an overwritten or deleted BlobRef
 * is dropped. Updates live-ratio GC accounting for the owning blob file.
 */
export function blobMarkGarbage(fileId: u32, recBytes: u32): void {
  const fid = <i32>fileId;
  if (fid < 0 || fid >= gNumBlobFiles) return;
  if (metaGet(BLOB_META_RECLAIMED_PTR, fid) != 0) return;

  const prevGarbage = metaGet(BLOB_META_GARBAGE_PTR, fid);
  const prevLive = metaGet(BLOB_META_LIVE_PTR, fid);
  const prevLiveRec = metaGet(BLOB_META_LIVE_REC_PTR, fid);

  metaSet(BLOB_META_GARBAGE_PTR, fid, prevGarbage + recBytes);
  metaSet(BLOB_META_LIVE_PTR, fid, prevLive >= recBytes ? prevLive - recBytes : 0);
  if (prevLiveRec > 0) {
    metaSet(BLOB_META_LIVE_REC_PTR, fid, prevLiveRec - 1);
  }
  addGarbageMarked(<u64>recBytes);
}

/**
 * Verifies integrity of a blob record in the slab and returns its payload checksum.
 */
export function blobVerifyAndHash(slabOff: u32, expectedSeq: u64): u32 {
  const ptr = BLOB_SLAB_PTR + <usize>slabOff;
  const magic = load<u32>(ptr + 0);
  if (magic != BLOB_MAGIC) unreachable();

  const len = load<u32>(ptr + 4);
  const seq = load<u64>(ptr + 8);
  const storedCsum = load<u32>(ptr + 24);
  if (seq != expectedSeq) unreachable();

  const actualCsum = simdBlobChecksum(ptr + <usize>BLOB_HDR_BYTES, <i32>len);
  if (actualCsum != storedCsum) unreachable();
  return actualCsum;
}
