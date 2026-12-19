import { ArchiveWriter } from "./allocator";
import { MapEntryInput, archiveHashMapAt } from "./hash_table";

// Archived schema layouts:
// ArchivedComponent (16 bytes, align 4):
//   0..4: kind (u32), 4..8: flags (u32), 8..12: x (f32), 12..16: y (f32)
// ArchivedEntity (24 bytes, align 8):
//   0..8: id (u64), 8..16: name (ArchivedString), 16..24: components (ArchivedVec: relPtr32 + len)
// ArchivedRegion (24 bytes, align 4):
//   0..4: regionId (u32), 4..8: boundsChecksum (u32), 8..16: title (ArchivedString), 16..24: entities (ArchivedVec)
// ArchivedWorld (40 bytes, align 8):
//   0..4: magic ('RKYV' = 0x524B5956), 4..8: version (1), 8..16: tick (u64),
//  16..24: regions (ArchivedVec), 24..40: entityIndex (ArchivedHashMap)
//
// Final buffer footer/root header:
//   At offset 0 (4 bytes): rootRelPtr (i32 relative from offset 0 to ArchivedWorld at end)

export const WORLD_MAGIC: u32 = 0x524B5956;
export const COMPONENT_SIZE: i32 = 16;
export const ENTITY_SIZE: i32 = 24;
export const REGION_SIZE: i32 = 24;
export const WORLD_SIZE: i32 = 40;

const MAX_KEYS: i32 = 256;
const gKeyScratch = new StaticArray<u8>(8192);
const gMapInputs = new StaticArray<MapEntryInput>(MAX_KEYS);
let gMapInit = false;

function ensureMapInputs(): void {
  if (gMapInit) return;
  for (let i = 0; i < MAX_KEYS; i++) {
    unchecked((gMapInputs[i] = new MapEntryInput()));
  }
  gMapInit = true;
}

@inline
function splitmix64(state: u64): u64 {
  let z = state + 0x9E3779B97F4A7C15;
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
  z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
  return z ^ (z >> 31);
}

function writeAsciiUint(dst: usize, val: i32): i32 {
  if (val == 0) {
    store<u8>(dst, 0x30);
    return 1;
  }
  let v = val;
  let len: i32 = 0;
  let t = v;
  while (t > 0) {
    len++;
    t /= 10;
  }
  for (let i = len - 1; i >= 0; i--) {
    store<u8>(dst + <usize>i, <u8>(0x30 + (v % 10)));
    v /= 10;
  }
  return len;
}

export function buildEntityKey(dst: usize, regionIdx: i32, entityIdx: i32): i32 {
  // "ent_<r>_<e>" (some <= 7 bytes inline, most > 7 bytes out-of-line!)
  let p: i32 = 0;
  store<u8>(dst + <usize>p, 0x65); p++; // 'e'
  store<u8>(dst + <usize>p, 0x6E); p++; // 'n'
  store<u8>(dst + <usize>p, 0x74); p++; // 't'
  store<u8>(dst + <usize>p, 0x5F); p++; // '_'
  p += writeAsciiUint(dst + <usize>p, regionIdx);
  store<u8>(dst + <usize>p, 0x5F); p++; // '_'
  p += writeAsciiUint(dst + <usize>p, entityIdx);
  return p;
}

// Archives a full multi-region Entity-Component graph + HashMap bottom-up into `bufPtr[0..cap]`.
// Returns total archived byte length.
export function serializeSyntheticWorld(
  bufPtr: usize,
  cap: i32,
  regionCount: i32,
  entitiesPerRegion: i32
): i32 {
  ensureMapInputs();
  const w = new ArchiveWriter();
  w.init(bufPtr, cap);

  // Reserve 8 bytes at offset 0 for [rootRelPtr32, totalSize32]
  const hdrOff = w.allocAligned(8, 8);
  if (hdrOff != 0) return -1;

  const keyScratchPtr = changetype<usize>(gKeyScratch);
  let keyScratchPos: i32 = 0;
  let totalMapEntries: i32 = 0;
  let rng: u64 = 0x13579BDF2468ACE0;

  // 1. Archive regions' children (components & entities) bottom-up
  w.init(bufPtr, cap);
  w.allocAligned(8, 8);

  const entityArrayOffsets = new StaticArray<i32>(32);
  const entityArrayCounts = new StaticArray<i32>(32);

  for (let r = 0; r < regionCount; r++) {
    // Allocate entity array for region r after its components? Even better:
    // Serialize components for all entities in region r, remembering their offsets,
    // THEN allocate the ArchivedEntity[entitiesPerRegion] array!
    const compOffsets = new StaticArray<i32>(32);
    const compCounts = new StaticArray<i32>(32);
    const entNameKeyPos = new StaticArray<i32>(32);
    const entNameKeyLen = new StaticArray<i32>(32);

    for (let e = 0; e < entitiesPerRegion; e++) {
      rng = splitmix64(rng);
      const compCount = 2 + (<i32>(rng & 3));
      const cOff = w.allocAligned(compCount * COMPONENT_SIZE, 4);
      if (cOff < 0) return -1;

      for (let c = 0; c < compCount; c++) {
        rng = splitmix64(rng);
        const item = cOff + c * COMPONENT_SIZE;
        store<u32>(w.base + <usize>item, <u32>(1 + ((r + e + c) & 7)));
        store<u32>(w.base + <usize>(item + 4), <u32>(rng & 0xFFFF));
        store<f32>(w.base + <usize>(item + 8), <f32>(r * 10 + e) * 0.5);
        store<f32>(w.base + <usize>(item + 12), <f32>(<i32>(rng & 0xFF) - 128) * 0.25);
      }
      unchecked((compOffsets[e] = cOff));
      unchecked((compCounts[e] = compCount));

      // Build entity key in scratch for both entity.name and hash map
      const kLen = buildEntityKey(keyScratchPtr + <usize>keyScratchPos, r, e);
      unchecked((entNameKeyPos[e] = keyScratchPos));
      unchecked((entNameKeyLen[e] = kLen));

      const mapEnt = unchecked(gMapInputs[totalMapEntries]);
      mapEnt.keyOffsetInScratch = keyScratchPos;
      mapEnt.keyLen = kLen;
      mapEnt.regionIdx = <u32>r;
      mapEnt.entityIdx = <u32>e;
      totalMapEntries++;
      keyScratchPos += kLen;
    }

    const entsOff = w.allocAligned(entitiesPerRegion * ENTITY_SIZE, 8);
    if (entsOff < 0) return -1;

    for (let e = 0; e < entitiesPerRegion; e++) {
      const eOff = entsOff + e * ENTITY_SIZE;
      const eid: u64 = (<u64>r << 32) | <u64>(e + 100);
      store<u64>(w.base + <usize>eOff, eid);
      w.writeArchivedStringAt(
        eOff + 8,
        keyScratchPtr + <usize>unchecked(entNameKeyPos[e]),
        unchecked(entNameKeyLen[e])
      );
      // ArchivedVec: relPtr32 at eOff+16, len at eOff+20
      w.writeRelPtr32(eOff + 16, unchecked(compOffsets[e]));
      store<u32>(w.base + <usize>(eOff + 20), <u32>unchecked(compCounts[e]));
    }

    unchecked((entityArrayOffsets[r] = entsOff));
    unchecked((entityArrayCounts[r] = entitiesPerRegion));
  }

  const regTitleTmp = new StaticArray<u8>(32);
  const regTitlePtr = changetype<usize>(regTitleTmp);
  // 2. Allocate ArchivedRegion[] array AFTER all entity arrays (strictly topological!)
  const regionsOff = w.allocAligned(regionCount * REGION_SIZE, 4);
  if (regionsOff < 0) return -1;
  for (let r = 0; r < regionCount; r++) {
    const rOff = regionsOff + r * REGION_SIZE;
    store<u32>(w.base + <usize>rOff, <u32>(r + 1));
    store<u32>(w.base + <usize>(rOff + 4), <u32>(0xA5000000 ^ (r * 0x01010101)));

    // Mix short inline titles ("sec_0") and longer out-of-line titles ("sector_region_10")
    let tLen: i32 = 0;
    if (r < 6) {
      store<u8>(regTitlePtr + 0, 0x73); // 's'
      store<u8>(regTitlePtr + 1, 0x65); // 'e'
      store<u8>(regTitlePtr + 2, 0x63); // 'c'
      store<u8>(regTitlePtr + 3, 0x5F); // '_'
      tLen = 4 + writeAsciiUint(regTitlePtr + 4, r);
    } else {
      store<u8>(regTitlePtr + 0, 0x73); // 's'
      store<u8>(regTitlePtr + 1, 0x65); // 'e'
      store<u8>(regTitlePtr + 2, 0x63); // 'c'
      store<u8>(regTitlePtr + 3, 0x74); // 't'
      store<u8>(regTitlePtr + 4, 0x6F); // 'o'
      store<u8>(regTitlePtr + 5, 0x72); // 'r'
      store<u8>(regTitlePtr + 6, 0x5F); // '_'
      store<u8>(regTitlePtr + 7, 0x72); // 'r'
      tLen = 8 + writeAsciiUint(regTitlePtr + 8, r);
    }
    w.writeArchivedStringAt(rOff + 8, regTitlePtr, tLen);
    w.writeRelPtr32(rOff + 16, unchecked(entityArrayOffsets[r]));
    store<u32>(w.base + <usize>(rOff + 20), <u32>unchecked(entityArrayCounts[r]));
  }

  // 3. Allocate ArchivedWorld root struct AFTER hash table control/buckets (so root -> map internals are backward or self-contained)
  const worldOff = w.allocAligned(WORLD_SIZE, 8);
  if (worldOff < 0) return -1;
  store<u32>(w.base + <usize>worldOff, WORLD_MAGIC);
  store<u32>(w.base + <usize>(worldOff + 4), 1);
  store<u64>(w.base + <usize>(worldOff + 8), 9876543210);
  w.writeRelPtr32(worldOff + 16, regionsOff);
  store<u32>(w.base + <usize>(worldOff + 20), <u32>regionCount);

  if (!archiveHashMapAt(w, worldOff + 24, keyScratchPtr, gMapInputs, totalMapEntries)) {
    return -1;
  }

  // Write root pointer at offset 0 pointing forward to worldOff, plus total byte size at offset 4
  w.writeRelPtr32(0, worldOff);
  store<u32>(w.base + 4, <u32>w.pos);

  return w.err ? -1 : w.pos;
}
