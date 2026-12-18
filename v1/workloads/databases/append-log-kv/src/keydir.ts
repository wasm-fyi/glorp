import { fnv1a32 } from "./crc32";

// Open-addressing keydir mapping key -> (segId, keyPos, ksz, valPos, vsz, tstamp)
// Uses backward-shift deletion (Knuth Algorithm R) so probe chains remain compact.

export const KEYDIR_CAP: u32 = 2048;
const KEYDIR_MASK: u32 = KEYDIR_CAP - 1;
// Slot layout (32 bytes):
// +0:  occupied (u32: 0=empty, 1=occupied)
// +4:  keyHash (u32)
// +8:  segId (u32)
// +12: keyPos (u32)
// +16: ksz (u32)
// +20: valPos (u32)
// +24: vsz (u32)
// +28: tstamp (u32)
const SLOT_STRIDE: usize = 32;
const KEYDIR_BUF: usize = memory.data(<i32>(KEYDIR_CAP * <u32>SLOT_STRIDE));

export let keydirCount: u32 = 0;

export function keydirReset(): void {
  keydirCount = 0;
  for (let i: u32 = 0; i < KEYDIR_CAP; i++) {
    store<u32>(KEYDIR_BUF + (<usize>i) * SLOT_STRIDE, 0);
  }
}

@inline
function slotBase(idx: u32): usize {
  return KEYDIR_BUF + (<usize>idx) * SLOT_STRIDE;
}

@inline
export function slotOccupied(idx: u32): u32 {
  return load<u32>(slotBase(idx));
}

@inline
export function slotSegId(idx: u32): u32 {
  return load<u32>(slotBase(idx) + 8);
}

@inline
export function slotKeyPos(idx: u32): u32 {
  return load<u32>(slotBase(idx) + 12);
}

@inline
export function slotKsz(idx: u32): u32 {
  return load<u32>(slotBase(idx) + 16);
}

@inline
export function slotValPos(idx: u32): u32 {
  return load<u32>(slotBase(idx) + 20);
}

@inline
export function slotVsz(idx: u32): u32 {
  return load<u32>(slotBase(idx) + 24);
}

@inline
export function slotTstamp(idx: u32): u32 {
  return load<u32>(slotBase(idx) + 28);
}

function bytesEqual(a: usize, b: usize, len: u32): bool {
  for (let i: u32 = 0; i < len; i++) {
    if (load<u8>(a + <usize>i) != load<u8>(b + <usize>i)) return false;
  }
  return true;
}

function copySlot(dstIdx: u32, srcIdx: u32): void {
  const d = slotBase(dstIdx);
  const s = slotBase(srcIdx);
  for (let off: usize = 0; off < SLOT_STRIDE; off += 4) {
    store<u32>(d + off, load<u32>(s + off));
  }
}

export function keydirFind(
  keyPtr: usize,
  ksz: u32,
  seg0Ptr: usize,
  seg1Ptr: usize
): i32 {
  const h = fnv1a32(keyPtr, ksz);
  let idx = h & KEYDIR_MASK;
  for (let step: u32 = 0; step < KEYDIR_CAP; step++) {
    const base = slotBase(idx);
    if (load<u32>(base) == 0) return -1;
    if (load<u32>(base + 4) == h && load<u32>(base + 16) == ksz) {
      const segPtr = load<u32>(base + 8) == 0 ? seg0Ptr : seg1Ptr;
      if (bytesEqual(keyPtr, segPtr + <usize>load<u32>(base + 12), ksz)) {
        return <i32>idx;
      }
    }
    idx = (idx + 1) & KEYDIR_MASK;
  }
  return -1;
}

// Insert or update keydir entry; returns previous record length (15 + ksz + vsz) if overwritten, else 0
export function keydirPut(
  keyPtr: usize,
  ksz: u32,
  segId: u32,
  keyPos: u32,
  valPos: u32,
  vsz: u32,
  tstamp: u32,
  seg0Ptr: usize,
  seg1Ptr: usize
): u32 {
  const h = fnv1a32(keyPtr, ksz);
  let idx = h & KEYDIR_MASK;
  for (let step: u32 = 0; step < KEYDIR_CAP; step++) {
    const base = slotBase(idx);
    const occ = load<u32>(base);
    if (occ == 0) {
      store<u32>(base, 1);
      store<u32>(base + 4, h);
      store<u32>(base + 8, segId);
      store<u32>(base + 12, keyPos);
      store<u32>(base + 16, ksz);
      store<u32>(base + 20, valPos);
      store<u32>(base + 24, vsz);
      store<u32>(base + 28, tstamp);
      keydirCount++;
      return 0;
    }
    if (load<u32>(base + 4) == h && load<u32>(base + 16) == ksz) {
      const segPtr = load<u32>(base + 8) == 0 ? seg0Ptr : seg1Ptr;
      if (bytesEqual(keyPtr, segPtr + <usize>load<u32>(base + 12), ksz)) {
        const oldRecBytes: u32 = 15 + ksz + load<u32>(base + 24);
        store<u32>(base + 8, segId);
        store<u32>(base + 12, keyPos);
        store<u32>(base + 20, valPos);
        store<u32>(base + 24, vsz);
        store<u32>(base + 28, tstamp);
        return oldRecBytes;
      }
    }
    idx = (idx + 1) & KEYDIR_MASK;
  }
  return 0;
}

// Delete entry using backward-shift deletion; returns old record length if existed, else 0
export function keydirDelete(
  keyPtr: usize,
  ksz: u32,
  seg0Ptr: usize,
  seg1Ptr: usize
): u32 {
  const found = keydirFind(keyPtr, ksz, seg0Ptr, seg1Ptr);
  if (found < 0) return 0;

  let i: u32 = <u32>found;
  const oldRecBytes: u32 = 15 + slotKsz(i) + slotVsz(i);

  let j: u32 = i;
  while (true) {
    j = (j + 1) & KEYDIR_MASK;
    const jBase = slotBase(j);
    if (load<u32>(jBase) == 0) break;
    const k = load<u32>(jBase + 4) & KEYDIR_MASK;
    if ((j > i && (k <= i || k > j)) || (j < i && (k <= i && k > j))) {
      copySlot(i, j);
      i = j;
    }
  }
  store<u32>(slotBase(i), 0);
  keydirCount--;
  return oldRecBytes;
}
