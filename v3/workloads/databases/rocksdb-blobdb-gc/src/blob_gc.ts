import {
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
  SST_ENTRIES_PTR,
  SST_ENTRY_BYTES,
  SST_FILE_ACTIVE_PTR,
  SST_FILE_COUNT_PTR,
  SST_FILE_START_PTR,
  addBlobsRewritten,
  addBytesReclaimed,
  gActiveBlobFile,
  gBlobSlabTop,
  gNumBlobFiles,
  gNumSstFiles,
  incGcPasses,
  setBlobSlabTop,
} from "./arena";
import {
  BLOB_MAGIC,
  blobAppend,
  blobCreateNewFile,
  blobSealActive,
  blobVerifyAndHash,
  metaGet,
  metaSet,
} from "./blob_slab";
import {
  VAL_BLOB_REF,
  entryGetBlobOff,
  entryGetFileId,
  entryGetSeq,
  entryGetType,
  entrySetBlobOff,
  entrySetFileId,
  sstLookupEntry,
} from "./sst_compaction";
import { simdEvalBlobGcBatch4 } from "./simd_ops";

/**
 * RocksDB BlobDB Space-Reclaim GC Pass:
 *   1. Uses Wasm 3.0 relaxed-SIMD (i32x4.relaxed_laneselect) to evaluate 4 blob files
 *      at a time and select fragmented files whose live ratio < cutoffPermille.
 *   2. Iterates all active SST entries pointing to victim blob files, verifies
 *      liveness & payload integrity, and rewrites live blobs into compacted
 *      destination blob files (updating SST BlobRefs in place).
 *   3. Marks victim blob files as reclaimed and compacts the blob slab arena when
 *      dead space exceeds threshold so repeated runs stay bounded in memory.
 */
export function runBlobDbGc(cutoffPermille: i32, generation: u32): u32 {
  blobSealActive();

  // Identify victim blob files via SIMD batch evaluation
  let victimMaskLo: u32 = 0;
  let victimMaskHi: u32 = 0;
  let victimCount: u32 = 0;

  let base: i32 = 0;
  while (base < gNumBlobFiles) {
    const m = simdEvalBlobGcBatch4(
      BLOB_META_SEALED_PTR,
      BLOB_META_RECLAIMED_PTR,
      BLOB_META_TOTAL_PTR,
      BLOB_META_LIVE_PTR,
      base,
      cutoffPermille
    );
    for (let lane: i32 = 0; lane < 4; lane++) {
      const fid = base + lane;
      if (fid >= gNumBlobFiles) break;
      if ((m & (1 << lane)) != 0) {
        if (fid < 32) victimMaskLo |= (1 << fid);
        else victimMaskHi |= (1 << (fid - 32));
        victimCount++;
      }
    }
    base += 4;
  }

  if (victimCount == 0) return 0;

  incGcPasses();
  blobCreateNewFile(generation);

  let rewritten: u32 = 0;
  let reclaimedBytes: u64 = 0;

  // Scan all active SSTable entries and relocate live blobs from victim files
  for (let s: i32 = 0; s < gNumSstFiles; s++) {
    if (load<u32>(SST_FILE_ACTIVE_PTR + <usize>(s << 2)) == 0) continue;
    const st = <i32>load<u32>(SST_FILE_START_PTR + <usize>(s << 2));
    const cnt = <i32>load<u32>(SST_FILE_COUNT_PTR + <usize>(s << 2));

    for (let idx: i32 = 0; idx < cnt; idx++) {
      const entPtr = SST_ENTRIES_PTR + <usize>((st + idx) * SST_ENTRY_BYTES);
      if (entryGetType(entPtr) != VAL_BLOB_REF) continue;

      const fid = entryGetFileId(entPtr);
      const isVictim =
        fid < 32
          ? (victimMaskLo & (1 << <i32>fid)) != 0
          : (victimMaskHi & (1 << <i32>(fid - 32))) != 0;
      if (!isVictim) continue;

      // Verify this SST entry is still the latest live version for this key
      const latest = sstLookupEntry(entPtr);
      if (latest != entPtr) continue;

      const oldOff = entryGetBlobOff(entPtr);
      const oldRecPtr = BLOB_SLAB_PTR + <usize>oldOff;
      const magic = load<u32>(oldRecPtr);
      if (magic != BLOB_MAGIC) unreachable();

      const payloadLen = load<u32>(oldRecPtr + 4);
      const seq = entryGetSeq(entPtr);
      const _csum = blobVerifyAndHash(oldOff, seq);

      const packed = blobAppend(
        entPtr,
        seq,
        oldRecPtr + <usize>BLOB_HDR_BYTES,
        payloadLen,
        generation
      );
      const newFileId = <u32>(packed >> 32);
      const newOff = <u32>(packed & 0xFFFFFFFF);
      entrySetFileId(entPtr, newFileId);
      entrySetBlobOff(entPtr, newOff);
      rewritten++;
    }
  }

  blobSealActive();

  // Reclaim all victim blob files
  for (let fid: i32 = 0; fid < gNumBlobFiles; fid++) {
    const isVictim =
      fid < 32
        ? (victimMaskLo & (1 << fid)) != 0
        : (victimMaskHi & (1 << (fid - 32))) != 0;
    if (!isVictim) continue;

    reclaimedBytes += <u64>metaGet(BLOB_META_TOTAL_PTR, fid);
    metaSet(BLOB_META_RECLAIMED_PTR, fid, 1);
    metaSet(BLOB_META_LIVE_PTR, fid, 0);
    metaSet(BLOB_META_LIVE_REC_PTR, fid, 0);
    metaSet(BLOB_META_GARBAGE_PTR, fid, 0);
  }

  // If slab arena usage exceeds 70%, compact live blob files to base 0 cleanly
  if (gBlobSlabTop > <u32>((BLOB_SLAB_CAP * 7) / 10)) {
    compactBlobArenaInPlace();
  }

  addBlobsRewritten(rewritten);
  addBytesReclaimed(reclaimedBytes);
  return rewritten;
}

/**
 * Compacts non-reclaimed blob files down to offset 0 in BLOB_SLAB_PTR and
 * shifts matching SST BlobRef offsets accordingly.
 */
function compactBlobArenaInPlace(): void {
  let writeCursor: u32 = 0;

  for (let fid: i32 = 0; fid < gNumBlobFiles; fid++) {
    if (metaGet(BLOB_META_RECLAIMED_PTR, fid) != 0) continue;
    const total = metaGet(BLOB_META_TOTAL_PTR, fid);
    if (total == 0) continue;

    const oldBase = metaGet(BLOB_META_BASE_PTR, fid);
    if (oldBase != writeCursor) {
      const delta: i64 = <i64>writeCursor - <i64>oldBase;
      memory.copy(
        BLOB_SLAB_PTR + <usize>writeCursor,
        BLOB_SLAB_PTR + <usize>oldBase,
        <usize>total
      );
      metaSet(BLOB_META_BASE_PTR, fid, writeCursor);

      // Update SST offsets pointing into this blob file
      for (let s: i32 = 0; s < gNumSstFiles; s++) {
        if (load<u32>(SST_FILE_ACTIVE_PTR + <usize>(s << 2)) == 0) continue;
        const st = <i32>load<u32>(SST_FILE_START_PTR + <usize>(s << 2));
        const cnt = <i32>load<u32>(SST_FILE_COUNT_PTR + <usize>(s << 2));
        for (let idx: i32 = 0; idx < cnt; idx++) {
          const entPtr = SST_ENTRIES_PTR + <usize>((st + idx) * SST_ENTRY_BYTES);
          if (
            entryGetType(entPtr) == VAL_BLOB_REF &&
            entryGetFileId(entPtr) == <u32>fid
          ) {
            const oldOff = entryGetBlobOff(entPtr);
            entrySetBlobOff(entPtr, <u32>(<i64>oldOff + delta));
          }
        }
      }
    }
    writeCursor += total;
  }

  setBlobSlabTop(writeCursor);
  if (gActiveBlobFile >= 0 && metaGet(BLOB_META_RECLAIMED_PTR, gActiveBlobFile) != 0) {
    // Safety guard (active file should already be sealed before GC)
    metaSet(BLOB_META_GEN_PTR, gActiveBlobFile, metaGet(BLOB_META_GEN_PTR, gActiveBlobFile));
  }
}
