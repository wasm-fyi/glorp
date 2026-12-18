import { crc32Update, initCrcTable } from "./crc32";
import {
  keydirCount,
  keydirDelete,
  keydirFind,
  keydirPut,
  keydirReset,
  slotKeyPos,
  slotKsz,
  slotOccupied,
  slotSegId,
  slotTstamp,
  slotValPos,
  slotVsz,
  KEYDIR_CAP,
} from "./keydir";

// Record frame header (15 bytes):
// [0..3]:  crc32 (u32, covers bytes [4 .. 15 + ksz + vsz))
// [4..7]:  tstamp (u32)
// [8..9]:  ksz (u16)
// [10..13]: vsz (u32)
// [14]:    flags (u8: 0=live, 1=tombstone)
export const HEADER_SIZE: u32 = 15;
export const FLAG_LIVE: u8 = 0;
export const FLAG_TOMBSTONE: u8 = 1;

export const SEG_CAP: u32 = 262144; // 256 KiB per segment
export const SEG_0: usize = memory.data(SEG_CAP);
export const SEG_1: usize = memory.data(SEG_CAP);

export let activeSeg: u32 = 0;
export let activeOffset: u32 = 0;
export let deadBytes: u32 = 0;
export let logicalClock: u32 = 0;
export let compactionsDone: u32 = 0;

@inline
function segPtr(segId: u32): usize {
  return segId == 0 ? SEG_0 : SEG_1;
}

function copyBytes(dst: usize, src: usize, len: u32): void {
  for (let i: u32 = 0; i < len; i++) {
    store<u8>(dst + <usize>i, load<u8>(src + <usize>i));
  }
}

export function bitcaskReset(): void {
  initCrcTable();
  keydirReset();
  activeSeg = 0;
  activeOffset = 0;
  deadBytes = 0;
  logicalClock = 1;
  compactionsDone = 0;
}

function appendRecord(
  segId: u32,
  offset: u32,
  tstamp: u32,
  flags: u8,
  keyPtr: usize,
  ksz: u32,
  valPtr: usize,
  vsz: u32
): u32 {
  const base = segPtr(segId) + <usize>offset;
  store<u32>(base + 4, tstamp);
  store<u16>(base + 8, <u16>ksz);
  store<u32>(base + 10, vsz);
  store<u8>(base + 14, flags);
  copyBytes(base + HEADER_SIZE, keyPtr, ksz);
  if (vsz > 0) {
    copyBytes(base + HEADER_SIZE + <usize>ksz, valPtr, vsz);
  }
  const bodyLen: u32 = (HEADER_SIZE - 4) + ksz + vsz;
  const crc = crc32Update(0, base + 4, bodyLen);
  store<u32>(base, crc);
  return HEADER_SIZE + ksz + vsz;
}

export function verifyRecordAt(segId: u32, recOffset: u32): bool {
  const base = segPtr(segId) + <usize>recOffset;
  const storedCrc = load<u32>(base);
  const ksz = <u32>load<u16>(base + 8);
  const vsz = load<u32>(base + 10);
  const bodyLen: u32 = (HEADER_SIZE - 4) + ksz + vsz;
  const calc = crc32Update(0, base + 4, bodyLen);
  return storedCrc == calc;
}

export function kvPut(keyPtr: usize, ksz: u32, valPtr: usize, vsz: u32): bool {
  const recSize = HEADER_SIZE + ksz + vsz;
  if (activeOffset + recSize > SEG_CAP) {
    if (!mergeCompact()) return false;
    if (activeOffset + recSize > SEG_CAP) return false;
  }

  const ts = logicalClock++;
  const recOff = activeOffset;
  appendRecord(activeSeg, recOff, ts, FLAG_LIVE, keyPtr, ksz, valPtr, vsz);
  activeOffset += recSize;

  const keyPos = recOff + HEADER_SIZE;
  const valPos = keyPos + ksz;
  const oldBytes = keydirPut(keyPtr, ksz, activeSeg, keyPos, valPos, vsz, ts, SEG_0, SEG_1);
  deadBytes += oldBytes;
  return true;
}

export function kvDelete(keyPtr: usize, ksz: u32): bool {
  const recSize = HEADER_SIZE + ksz;
  if (activeOffset + recSize > SEG_CAP) {
    if (!mergeCompact()) return false;
    if (activeOffset + recSize > SEG_CAP) return false;
  }

  const ts = logicalClock++;
  const recOff = activeOffset;
  appendRecord(activeSeg, recOff, ts, FLAG_TOMBSTONE, keyPtr, ksz, 0, 0);
  activeOffset += recSize;

  const oldBytes = keydirDelete(keyPtr, ksz, SEG_0, SEG_1);
  deadBytes += oldBytes + recSize; // tombstone itself becomes dead space after deletion
  return true;
}

// Lookup key in keydir, verify full CRC-32 frame in log segment, and copy value to outPtr
export function kvGet(keyPtr: usize, ksz: u32, outValPtr: usize, outLenPtr: usize): bool {
  const slot = keydirFind(keyPtr, ksz, SEG_0, SEG_1);
  if (slot < 0) return false;

  const sIdx = <u32>slot;
  const segId = slotSegId(sIdx);
  const valPos = slotValPos(sIdx);
  const vsz = slotVsz(sIdx);
  const recOff = valPos - ksz - HEADER_SIZE;

  if (!verifyRecordAt(segId, recOff)) return false;

  copyBytes(outValPtr, segPtr(segId) + <usize>valPos, vsz);
  store<u32>(outLenPtr, vsz);
  return true;
}

// Sequential Bitcask merge compaction:
// Scans activeSeg from offset 0, copies only records that match the live keydir entry
// into the standby segment, updates keydir offsets atomically, and flips activeSeg.
export function mergeCompact(): bool {
  const srcSeg = activeSeg;
  const dstSeg: u32 = srcSeg ^ 1;
  const srcBase = segPtr(srcSeg);
  let scanOff: u32 = 0;
  let dstOff: u32 = 0;

  while (scanOff < activeOffset) {
    const recBase = srcBase + <usize>scanOff;
    const tstamp = load<u32>(recBase + 4);
    const ksz = <u32>load<u16>(recBase + 8);
    const vsz = load<u32>(recBase + 10);
    const flags = load<u8>(recBase + 14);
    const recSize = HEADER_SIZE + ksz + vsz;

    if (!verifyRecordAt(srcSeg, scanOff)) return false;

    if (flags == FLAG_LIVE) {
      const kPtr = recBase + HEADER_SIZE;
      const vPtr = kPtr + <usize>ksz;
      const slot = keydirFind(kPtr, ksz, SEG_0, SEG_1);
      if (slot >= 0) {
        const sIdx = <u32>slot;
        const expectedValPos = scanOff + HEADER_SIZE + ksz;
        if (slotSegId(sIdx) == srcSeg && slotValPos(sIdx) == expectedValPos && slotTstamp(sIdx) == tstamp) {
          if (dstOff + recSize > SEG_CAP) return false;
          appendRecord(dstSeg, dstOff, tstamp, FLAG_LIVE, kPtr, ksz, vPtr, vsz);
          const newKeyPos = dstOff + HEADER_SIZE;
          const newValPos = newKeyPos + ksz;
          keydirPut(kPtr, ksz, dstSeg, newKeyPos, newValPos, vsz, tstamp, SEG_0, SEG_1);
          dstOff += recSize;
        }
      }
    }

    scanOff += recSize;
  }

  activeSeg = dstSeg;
  activeOffset = dstOff;
  deadBytes = 0;
  compactionsDone++;
  return true;
}

// Crash recovery: wipes in-memory keydir completely and rebuilds it by sequentially
// scanning and CRC-verifying every record in activeSeg!
export function recoverFromLog(): u32 {
  const seg = activeSeg;
  const endOff = activeOffset;
  const base = segPtr(seg);

  keydirReset();
  let scanOff: u32 = 0;
  let recordsReplayed: u32 = 0;

  while (scanOff < endOff) {
    if (!verifyRecordAt(seg, scanOff)) return 0xffffffff;
    const recBase = base + <usize>scanOff;
    const tstamp = load<u32>(recBase + 4);
    const ksz = <u32>load<u16>(recBase + 8);
    const vsz = load<u32>(recBase + 10);
    const flags = load<u8>(recBase + 14);
    const recSize = HEADER_SIZE + ksz + vsz;
    const kPtr = recBase + HEADER_SIZE;

    if (flags == FLAG_LIVE) {
      const keyPos = scanOff + HEADER_SIZE;
      const valPos = keyPos + ksz;
      keydirPut(kPtr, ksz, seg, keyPos, valPos, vsz, tstamp, SEG_0, SEG_1);
    } else {
      keydirDelete(kPtr, ksz, SEG_0, SEG_1);
    }

    scanOff += recSize;
    recordsReplayed++;
  }

  return recordsReplayed;
}

export function computeKeydirFingerprint(): u64 {
  let acc: u64 = 0xcbf29ce484222325;
  for (let i: u32 = 0; i < KEYDIR_CAP; i++) {
    if (slotOccupied(i) == 1) {
      acc ^= <u64>slotKeyPos(i) ^ (<u64>slotValPos(i) << 20) ^ (<u64>slotKsz(i) << 40) ^ (<u64>slotVsz(i) << 48);
      acc *= 0x100000001b3;
    }
  }
  return acc ^ (<u64>keydirCount << 32);
}
