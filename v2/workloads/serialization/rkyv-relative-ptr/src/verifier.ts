import {
  WORLD_MAGIC,
  COMPONENT_SIZE,
  ENTITY_SIZE,
  REGION_SIZE,
  WORLD_SIZE,
} from "./archive";
import { BUCKET_SIZE, MAP_CTRL_EMPTY } from "./hash_table";
import { fnv1aBytes, readArchivedStringPtr, readArchivedStringLen } from "./allocator";

// Reference-types function dispatch table for per-node archived verification!
type NodeVerifierFn = (base: usize, nodeOff: i32, bufLen: i32) => bool;
const gVerifierTable = new StaticArray<NodeVerifierFn>(4);

function checkRelPtr(
  slotOff: i32,
  targetCount: i32,
  elemSize: i32,
  align: i32,
  bufLen: i32,
  base: usize,
  requireBackward: bool
): i32 {
  if (slotOff < 0 || slotOff + 4 > bufLen) return -1;
  const rel = load<i32>(base + <usize>slotOff);
  if (requireBackward && rel >= 0) return -1;
  const target = slotOff + rel;
  if (target < 8 || target >= bufLen) return -1;
  if ((target & (align - 1)) != 0) return -1;
  const bytes = targetCount * elemSize;
  if (bytes < 0 || target + bytes > bufLen) return -1;
  return target;
}

function verifyArchivedString(base: usize, strOff: i32, bufLen: i32): bool {
  if (strOff < 8 || strOff + 8 > bufLen) return false;
  const tag = load<u8>(base + <usize>(strOff + 7));
  if ((tag & 1) != 0) {
    const len = <i32>(tag >> 1);
    return len >= 0 && len <= 7;
  }
  const rawLen = load<u32>(base + <usize>(strOff + 4));
  const len = <i32>(rawLen >> 1);
  if (len <= 7 || len > 1024) return false;
  const target = checkRelPtr(strOff, len, 1, 1, bufLen, base, false);
  return target >= 8;
}

function verifyComponentNode(base: usize, compOff: i32, bufLen: i32): bool {
  if (compOff < 8 || compOff + COMPONENT_SIZE > bufLen || (compOff & 3) != 0) return false;
  const kind = load<u32>(base + <usize>compOff);
  return kind >= 1 && kind <= 8;
}

function verifyEntityNode(base: usize, entOff: i32, bufLen: i32): bool {
  if (entOff < 8 || entOff + ENTITY_SIZE > bufLen || (entOff & 7) != 0) return false;
  if (!verifyArchivedString(base, entOff + 8, bufLen)) return false;
  const compCount = <i32>load<u32>(base + <usize>(entOff + 20));
  if (compCount < 0 || compCount > 64) return false;
  const compsOff = checkRelPtr(entOff + 16, compCount, COMPONENT_SIZE, 4, bufLen, base, true);
  if (compsOff < 0) return false;

  const compVerifier = unchecked(gVerifierTable[0]);
  for (let c = 0; c < compCount; c++) {
    if (!compVerifier(base, compsOff + c * COMPONENT_SIZE, bufLen)) return false;
  }
  return true;
}

function verifyRegionNode(base: usize, regOff: i32, bufLen: i32): bool {
  if (regOff < 8 || regOff + REGION_SIZE > bufLen || (regOff & 3) != 0) return false;
  if (!verifyArchivedString(base, regOff + 8, bufLen)) return false;
  const entCount = <i32>load<u32>(base + <usize>(regOff + 20));
  if (entCount < 0 || entCount > 256) return false;
  const entsOff = checkRelPtr(regOff + 16, entCount, ENTITY_SIZE, 8, bufLen, base, true);
  if (entsOff < 0) return false;

  const entVerifier = unchecked(gVerifierTable[1]);
  for (let e = 0; e < entCount; e++) {
    if (!entVerifier(base, entsOff + e * ENTITY_SIZE, bufLen)) return false;
  }
  return true;
}

function verifyHashMapNode(base: usize, mapOff: i32, bufLen: i32): bool {
  if (mapOff < 8 || mapOff + 16 > bufLen || (mapOff & 3) != 0) return false;
  const mask = load<u32>(base + <usize>mapOff);
  const len = load<u32>(base + <usize>(mapOff + 4));
  const cap = <i32>(mask + 1);
  if (cap < 16 || (cap & (cap - 1)) != 0 || len >= <u32>cap) return false;

  const ctrlOff = checkRelPtr(mapOff + 8, cap, 1, 4, bufLen, base, false);
  const bucketsOff = checkRelPtr(mapOff + 12, cap, BUCKET_SIZE, 4, bufLen, base, false);
  if (ctrlOff < 0 || bucketsOff < 0) return false;

  let seen: u32 = 0;
  for (let s = 0; s < cap; s++) {
    const ctrl = load<u8>(base + <usize>(ctrlOff + s));
    if (ctrl == MAP_CTRL_EMPTY) continue;
    seen++;
    const bOff = bucketsOff + s * BUCKET_SIZE;
    if (!verifyArchivedString(base, bOff, bufLen)) return false;
    const kPtr = readArchivedStringPtr(base, bOff);
    const kLen = readArchivedStringLen(base, bOff);
    const h2 = <u8>((fnv1aBytes(kPtr, kLen) >> 56) & 0x7F);
    if (ctrl != h2) return false;
  }
  return seen == len;
}

let gVerifierInit: bool = false;
function ensureVerifierTable(): void {
  if (gVerifierInit) return;
  unchecked((gVerifierTable[0] = verifyComponentNode));
  unchecked((gVerifierTable[1] = verifyEntityNode));
  unchecked((gVerifierTable[2] = verifyRegionNode));
  unchecked((gVerifierTable[3] = verifyHashMapNode));
  gVerifierInit = true;
}

export function verifyArchivedWorld(base: usize, bufLen: i32): i32 {
  ensureVerifierTable();
  if (bufLen < 8 + WORLD_SIZE) return -1;
  const declaredLen = <i32>load<u32>(base + 4);
  if (declaredLen != bufLen) return -1;

  const worldRel = load<i32>(base);
  const worldOff = worldRel;
  if (worldOff < 8 || worldOff + WORLD_SIZE > bufLen || (worldOff & 7) != 0) return -1;

  if (load<u32>(base + <usize>worldOff) != WORLD_MAGIC) return -1;
  const regCount = <i32>load<u32>(base + <usize>(worldOff + 20));
  if (regCount <= 0 || regCount > 64) return -1;

  const regionsOff = checkRelPtr(worldOff + 16, regCount, REGION_SIZE, 4, bufLen, base, true);
  if (regionsOff < 0) return -1;

  const regVerifier = unchecked(gVerifierTable[2]);
  for (let r = 0; r < regCount; r++) {
    if (!regVerifier(base, regionsOff + r * REGION_SIZE, bufLen)) return -1;
  }

  const mapVerifier = unchecked(gVerifierTable[3]);
  if (!mapVerifier(base, worldOff + 24, bufLen)) return -1;

  return worldOff;
}
