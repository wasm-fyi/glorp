import {
  ArchiveWriter,
  fnv1aBytes,
  archivedStringEquals,
} from "./allocator";

// ArchivedHashMap layout (16 bytes, align 4):
//   0..4: capMask (u32, capacity - 1, power of 2)
//   4..8: len (u32)
//   8..12: ctrlRelPtr (i32 -> u8[cap], 0xFF = empty, 0x00..0xFE = h2 tag)
//  12..16: bucketsRelPtr (i32 -> ArchivedMapBucket[cap])
//
// ArchivedMapBucket layout (16 bytes, align 4):
//   0..8: key (ArchivedString)
//   8..12: regionIdx (u32)
//  12..16: entityIdx (u32)

export const MAP_CTRL_EMPTY: u8 = 0xFF;
export const BUCKET_SIZE: i32 = 16;

export class MapEntryInput {
  keyOffsetInScratch: i32 = 0;
  keyLen: i32 = 0;
  regionIdx: u32 = 0;
  entityIdx: u32 = 0;
}

export class LookupResult {
  found: bool = false;
  regionIdx: u32 = 0;
  entityIdx: u32 = 0;
}

// Serializes open-addressing hash map bottom-up into `w` and fills 16-byte header at `mapHdrOff`
export function archiveHashMapAt(
  w: ArchiveWriter,
  mapHdrOff: i32,
  keyScratchBase: usize,
  entries: StaticArray<MapEntryInput>,
  count: i32
): bool {
  if (w.err) return false;

  // Choose power-of-two capacity <= 70% load factor
  let cap: i32 = 16;
  while (cap * 7 < count * 10) {
    cap <<= 1;
  }
  const mask: u32 = <u32>(cap - 1);

  const ctrlOff = w.allocAligned(cap, 4);
  const bucketsOff = w.allocAligned(cap * BUCKET_SIZE, 4);
  if (ctrlOff < 0 || bucketsOff < 0) return false;

  memory.fill(w.base + <usize>ctrlOff, MAP_CTRL_EMPTY, <usize>cap);

  for (let i = 0; i < count; i++) {
    const ent = unchecked(entries[i]);
    const kPtr = keyScratchBase + <usize>ent.keyOffsetInScratch;
    const hash = fnv1aBytes(kPtr, ent.keyLen);
    const h2: u8 = <u8>((hash >> 56) & 0x7F); // 0x00..0x7F (never 0xFF)
    let slot: u32 = <u32>(hash & <u64>mask);

    while (true) {
      const ctrl = load<u8>(w.base + <usize>(ctrlOff + <i32>slot));
      if (ctrl == MAP_CTRL_EMPTY) {
        store<u8>(w.base + <usize>(ctrlOff + <i32>slot), h2);
        const bOff = bucketsOff + <i32>slot * BUCKET_SIZE;
        w.writeArchivedStringAt(bOff, kPtr, ent.keyLen);
        store<u32>(w.base + <usize>(bOff + 8), ent.regionIdx);
        store<u32>(w.base + <usize>(bOff + 12), ent.entityIdx);
        break;
      }
      slot = (slot + 1) & mask;
    }
  }

  store<u32>(w.base + <usize>mapHdrOff, mask);
  store<u32>(w.base + <usize>(mapHdrOff + 4), <u32>count);
  w.writeRelPtr32(mapHdrOff + 8, ctrlOff);
  w.writeRelPtr32(mapHdrOff + 12, bucketsOff);
  return !w.err;
}

export function archivedHashMapLookup(
  base: usize,
  mapHdrOff: i32,
  keyPtr: usize,
  keyLen: i32,
  out: LookupResult
): bool {
  out.found = false;
  const mask = load<u32>(base + <usize>mapHdrOff);
  const ctrlRel = load<i32>(base + <usize>(mapHdrOff + 8));
  const bucketsRel = load<i32>(base + <usize>(mapHdrOff + 12));
  const ctrlBase = base + <usize>(mapHdrOff + 8 + ctrlRel);
  const bucketsBaseOff = mapHdrOff + 12 + bucketsRel;

  const hash = fnv1aBytes(keyPtr, keyLen);
  const h2: u8 = <u8>((hash >> 56) & 0x7F);
  let slot: u32 = <u32>(hash & <u64>mask);

  for (let probe: u32 = 0; probe <= mask; probe++) {
    const ctrl = load<u8>(ctrlBase + <usize>slot);
    if (ctrl == MAP_CTRL_EMPTY) return false;
    if (ctrl == h2) {
      const bOff = bucketsBaseOff + <i32>slot * BUCKET_SIZE;
      if (archivedStringEquals(base, bOff, keyPtr, keyLen)) {
        out.found = true;
        out.regionIdx = load<u32>(base + <usize>(bOff + 8));
        out.entityIdx = load<u32>(base + <usize>(bOff + 12));
        return true;
      }
    }
    slot = (slot + 1) & mask;
  }
  return false;
}
