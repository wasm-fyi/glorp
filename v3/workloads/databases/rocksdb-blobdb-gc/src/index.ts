import "./abort";
import {
  KEY_TMP_PTR,
  MAX_KEYS,
  arenaReset,
  gBlobSlabTop,
  gNumBlobFiles,
  gSstEntryTop,
  gTotalBlobsRewritten,
  gTotalBytesReclaimed,
  gTotalCompactions,
  gTotalGarbageMarked,
  gTotalGcPasses,
} from "./arena";
import { blobSealActive, blobVerifyAndHash, metaGet } from "./blob_slab";
import {
  BLOB_META_LIVE_PTR,
  BLOB_META_RECLAIMED_PTR,
  BLOB_META_TOTAL_PTR,
} from "./arena";
import { runBlobDbGc } from "./blob_gc";
import { makeDeterministicKey16, simdKeyFingerprint } from "./simd_ops";
import {
  VAL_BLOB_REF,
  VAL_INLINE,
  VAL_TOMBSTONE,
  dbDelete,
  dbPut,
  entryGetBlobOff,
  entryGetSeq,
  entryGetType,
  sstCompactAllToLevel,
  sstFlushMemtable,
  sstLookupEntry,
} from "./sst_compaction";

function mix64(h: u64, x: u64): u64 {
  let z = h ^ x;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function deterministicValLen(rng: u64, smallBias: bool): u32 {
  if (smallBias && (rng & 3) == 0) {
    return 64 + <u32>(rng & 127); // inline SST value (< 256 bytes)
  }
  return 280 + <u32>((rng >> 8) % 640); // Blob value (280..919 bytes)
}

/**
 * Pure, idempotent RocksDB BlobDB GC engine benchmark.
 * Exercises memtable -> L0 flush -> multi-level SST compaction -> blob garbage
 * ratio tracking -> relaxed-SIMD BlobDB GC slab rewrite -> post-GC verification.
 */
export function benchmark(): u64 {
  arenaReset();

  let rng: u64 = 0x524F434B_424C4F42;
  let checksum: u64 = 0xCBF29CE484222325;

  // Phase 1: Initial bulk ingest (1,536 keys across 4 shards)
  for (let i: u32 = 0; i < 1536; i++) {
    rng = rng * 6364136223846793005 + 1442695040888963407;
    makeDeterministicKey16(KEY_TMP_PTR, i, i & 3);
    dbPut(KEY_TMP_PTR, deterministicValLen(rng, true));
  }
  sstFlushMemtable();

  // Phase 2: Heavy overwrite wave (overwrites 75% of keys 0..1151 -> fragments early blob files)
  for (let round: u32 = 0; round < 2; round++) {
    for (let i: u32 = 0; i < 1152; i++) {
      if (((i + round) % 5) == 0) continue;
      rng = rng * 6364136223846793005 + 1442695040888963407;
      makeDeterministicKey16(KEY_TMP_PTR, i, i & 3);
      dbPut(KEY_TMP_PTR, deterministicValLen(rng, false));
    }
    sstFlushMemtable();
  }

  // Compact L0/L1 -> L2 to surface all superseded blob garbage counts
  sstCompactAllToLevel(2);
  blobSealActive();

  // Record pre-GC live byte total
  let preGcLiveBytes: u64 = 0;
  for (let fid: i32 = 0; fid < gNumBlobFiles; fid++) {
    if (metaGet(BLOB_META_RECLAIMED_PTR, fid) == 0) {
      preGcLiveBytes += <u64>metaGet(BLOB_META_LIVE_PTR, fid);
    }
  }

  // Phase 3: BlobDB GC pass #1 (cutoff 600 permille = 60% live threshold)
  const rewritten1 = runBlobDbGc(600, 2);
  checksum = mix64(checksum, <u64>rewritten1);

  // Phase 4: Delete wave (400 keys) + fresh inserts (512 keys)
  for (let i: u32 = 128; i < 528; i++) {
    makeDeterministicKey16(KEY_TMP_PTR, i, i & 3);
    dbDelete(KEY_TMP_PTR);
  }
  for (let i: u32 = 1536; i < 2048; i++) {
    rng = rng * 6364136223846793005 + 1442695040888963407;
    makeDeterministicKey16(KEY_TMP_PTR, i, i & 3);
    dbPut(KEY_TMP_PTR, deterministicValLen(rng, false));
  }
  sstFlushMemtable();
  sstCompactAllToLevel(2);

  // Phase 5: BlobDB GC pass #2 (cutoff 700 permille)
  const rewritten2 = runBlobDbGc(700, 3);
  checksum = mix64(checksum, <u64>rewritten2);

  // Phase 6: Full verification scan of all 2,048 logical keys
  let liveCount: u32 = 0;
  let blobHits: u32 = 0;
  let inlineHits: u32 = 0;
  let deletedCount: u32 = 0;

  for (let i: u32 = 0; i < 2048; i++) {
    makeDeterministicKey16(KEY_TMP_PTR, i, i & 3);
    const fp = simdKeyFingerprint(KEY_TMP_PTR);
    const entPtr = sstLookupEntry(KEY_TMP_PTR);
    if (entPtr == 0) {
      deletedCount++;
      checksum = mix64(checksum, <u64>fp ^ 0xDEAD);
      continue;
    }

    const typ = entryGetType(entPtr);
    if (typ == VAL_TOMBSTONE) {
      deletedCount++;
      checksum = mix64(checksum, <u64>fp ^ 0xBEEF);
    } else if (typ == VAL_BLOB_REF) {
      const seq = entryGetSeq(entPtr);
      const csum = blobVerifyAndHash(entryGetBlobOff(entPtr), seq);
      blobHits++;
      liveCount++;
      checksum = mix64(checksum, (<u64>csum << 32) | <u64>fp);
    } else if (typ == VAL_INLINE) {
      inlineHits++;
      liveCount++;
      checksum = mix64(checksum, entryGetSeq(entPtr) ^ <u64>fp);
    }
  }

  let postGcTotalBytes: u64 = 0;
  let postGcLiveBytes: u64 = 0;
  for (let fid: i32 = 0; fid < gNumBlobFiles; fid++) {
    if (metaGet(BLOB_META_RECLAIMED_PTR, fid) == 0) {
      postGcTotalBytes += <u64>metaGet(BLOB_META_TOTAL_PTR, fid);
      postGcLiveBytes += <u64>metaGet(BLOB_META_LIVE_PTR, fid);
    }
  }

  checksum = mix64(checksum, preGcLiveBytes);
  checksum = mix64(checksum, postGcLiveBytes);
  checksum = mix64(checksum, postGcTotalBytes);
  checksum = mix64(checksum, (<u64>liveCount << 32) | <u64>deletedCount);
  checksum = mix64(checksum, (<u64>blobHits << 32) | <u64>inlineHits);
  checksum = mix64(checksum, (<u64>gTotalCompactions << 32) | <u64>gTotalGcPasses);
  checksum = mix64(checksum, gTotalBytesReclaimed ^ gTotalGarbageMarked);
  checksum = mix64(checksum, (<u64>gTotalBlobsRewritten << 32) | <u64>gSstEntryTop);
  checksum = mix64(checksum, <u64>gBlobSlabTop);

  // Keep MAX_KEYS referenced cleanly
  if (liveCount > <u32>MAX_KEYS) unreachable();

  return checksum;
}
