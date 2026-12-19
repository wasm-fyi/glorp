import "./abort";
import {
  fnv1aBytes,
  readArchivedStringPtr,
  readArchivedStringLen,
} from "./allocator";
import {
  COMPONENT_SIZE,
  ENTITY_SIZE,
  REGION_SIZE,
  buildEntityKey,
  serializeSyntheticWorld,
} from "./archive";
import { LookupResult, archivedHashMapLookup } from "./hash_table";
import { verifyArchivedWorld } from "./verifier";

const ARCHIVE_CAP: i32 = 131072;
const RELOC_SHIFT: i32 = 256;

const gBufA = new StaticArray<u8>(ARCHIVE_CAP);
const gBufB = new StaticArray<u8>(ARCHIVE_CAP + RELOC_SHIFT);
const gQueryKey = new StaticArray<u8>(64);
const gLookup = new LookupResult();

@inline
function fnv1a64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function runKAT(): u64 {
  const bufA = changetype<usize>(gBufA);
  const bufB = changetype<usize>(gBufB) + <usize>RELOC_SHIFT;

  const sz = serializeSyntheticWorld(bufA, ARCHIVE_CAP, 3, 4);
  if (sz <= 0) return 0xDEAD0101;
  const worldOffA = verifyArchivedWorld(bufA, sz);
  if (worldOffA < 0) return 0xDEAD0102;

  // Relocate raw buffer via bulk-memory copy to a completely shifted address
  memory.copy(bufB, bufA, <usize>sz);
  const worldOffB = verifyArchivedWorld(bufB, sz);
  if (worldOffB != worldOffA) return 0xDEAD0103;

  // Zero-copy hash map lookup on relocated buffer without patching any pointers
  const keyPtr = changetype<usize>(gQueryKey);
  const kLen = buildEntityKey(keyPtr, 2, 3);
  if (!archivedHashMapLookup(bufB, worldOffB + 24, keyPtr, kLen, gLookup)) {
    return 0xDEAD0104;
  }
  if (gLookup.regionIdx != 2 || gLookup.entityIdx != 3) return 0xDEAD0105;

  // Adversarial safety checks on verifier:
  // 1. Out-of-bounds root relPtr must be rejected
  const savedRoot = load<i32>(bufB);
  store<i32>(bufB, sz + 100);
  if (verifyArchivedWorld(bufB, sz) >= 0) return 0xDEAD0106;

  // 2. Misaligned root relPtr (offset + 1) must be rejected
  store<i32>(bufB, savedRoot + 1);
  if (verifyArchivedWorld(bufB, sz) >= 0) return 0xDEAD0107;
  store<i32>(bufB, savedRoot);

  // 3. Forward/cyclic relPtr on regions vector must be rejected
  const savedRegRel = load<i32>(bufB + <usize>(worldOffB + 16));
  store<i32>(bufB + <usize>(worldOffB + 16), 4); // positive -> violates topological DAG invariant
  if (verifyArchivedWorld(bufB, sz) >= 0) return 0xDEAD0108;
  store<i32>(bufB + <usize>(worldOffB + 16), savedRegRel);

  return 0;
}

export function benchmark(): u64 {
  const katErr = runKAT();
  if (katErr != 0) return katErr;

  const bufA = changetype<usize>(gBufA);
  const bufB = changetype<usize>(gBufB) + <usize>RELOC_SHIFT;
  const keyPtr = changetype<usize>(gQueryKey);

  // Serialize 12 regions x 16 entities = 192 entities, ~500+ components, 192-entry ArchivedHashMap
  const REGIONS: i32 = 12;
  const ENTS_PER_REG: i32 = 16;
  const archiveLen = serializeSyntheticWorld(bufA, ARCHIVE_CAP, REGIONS, ENTS_PER_REG);
  if (archiveLen <= 0) return 0xDEAD0201;

  if (verifyArchivedWorld(bufA, archiveLen) < 0) return 0xDEAD0202;

  // Relocate entire archive buffer via bulk-memory memory.copy
  memory.copy(bufB, bufA, <usize>archiveLen);
  const worldOff = verifyArchivedWorld(bufB, archiveLen);
  if (worldOff < 0) return 0xDEAD0203;

  let h: u64 = 14695981039346656037;
  h = fnv1a64(h, <u64>archiveLen);
  h = fnv1a64(h, load<u64>(bufB + <usize>(worldOff + 8))); // tick

  const regCount = <i32>load<u32>(bufB + <usize>(worldOff + 20));
  const regionsRel = load<i32>(bufB + <usize>(worldOff + 16));
  const regionsOff = worldOff + 16 + regionsRel;

  // Zero-copy graph traversal directly over relocated bufB
  for (let r = 0; r < regCount; r++) {
    const rOff = regionsOff + r * REGION_SIZE;
    const tPtr = readArchivedStringPtr(bufB, rOff + 8);
    const tLen = readArchivedStringLen(bufB, rOff + 8);
    h = fnv1a64(h, fnv1aBytes(tPtr, tLen));

    const entCount = <i32>load<u32>(bufB + <usize>(rOff + 20));
    const entsRel = load<i32>(bufB + <usize>(rOff + 16));
    const entsOff = rOff + 16 + entsRel;

    for (let e = 0; e < entCount; e++) {
      const eOff = entsOff + e * ENTITY_SIZE;
      const eid = load<u64>(bufB + <usize>eOff);
      const compCount = <i32>load<u32>(bufB + <usize>(eOff + 20));
      const compsRel = load<i32>(bufB + <usize>(eOff + 16));
      const compsOff = eOff + 16 + compsRel;

      h = fnv1a64(h, eid);
      for (let c = 0; c < compCount; c++) {
        const cOff = compsOff + c * COMPONENT_SIZE;
        const kind = load<u32>(bufB + <usize>cOff);
        const flags = load<u32>(bufB + <usize>(cOff + 4));
        const xBits = load<u32>(bufB + <usize>(cOff + 8));
        const yBits = load<u32>(bufB + <usize>(cOff + 12));
        h = fnv1a64(h, (<u64>kind << 32) | <u64>flags);
        h = fnv1a64(h, (<u64>xBits << 32) | <u64>yBits);
      }
    }
  }

  // Zero-copy ArchivedHashMap lookups (192 hits + 192 misses)
  const mapOff = worldOff + 24;
  for (let r = 0; r < regCount; r++) {
    for (let e = 0; e < ENTS_PER_REG; e++) {
      const kLen = buildEntityKey(keyPtr, r, e);
      if (!archivedHashMapLookup(bufB, mapOff, keyPtr, kLen, gLookup)) {
        return 0xDEAD0301;
      }
      if (gLookup.regionIdx != <u32>r || gLookup.entityIdx != <u32>e) {
        return 0xDEAD0302;
      }
      h = fnv1a64(h, (<u64>gLookup.regionIdx << 16) | <u64>gLookup.entityIdx);

      // Negative lookup (non-existent key)
      const missLen = buildEntityKey(keyPtr, r + 100, e);
      if (archivedHashMapLookup(bufB, mapOff, keyPtr, missLen, gLookup)) {
        return 0xDEAD0303;
      }
    }
  }

  return h;
}
