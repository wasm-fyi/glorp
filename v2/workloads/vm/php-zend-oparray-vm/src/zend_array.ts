import { arenaAlloc, arenaCalloc, arenaCopy } from "./arena";
import {
  IS_ARRAY,
  IS_UNDEF,
  ZVAL_SIZE,
  zstrEquals,
  zvalCopyValue,
  zvalDelRef,
  zvalGetArrPtr,
  zvalGetType,
} from "./zval";

export const HASH_FLAG_PACKED: u8 = 1 << 0;

// ZendArray (HashTable) header in arena (36 bytes -> align 8 = 40):
// +0:  refcount (u32)
// +4:  flags (u8) -> HASH_FLAG_PACKED
// +8:  nTableSize (u32)
// +12: nNumOfElements (u32)
// +16: nNumUsed (u32)
// +20: nNextFreeElement (i32)
// +24: nTableMask (u32) -> (nTableSize - 1)
// +28: arData (u32) -> packed zvals OR Bucket[nTableSize]
// +32: arHash (u32) -> i32[nTableSize] open-addressing / chain index table (-1 = empty)
const ZARR_HDR_SIZE: usize = 40;

// Bucket layout in hash mode (32 bytes):
// +0:  val (Zval, 16 bytes)
// +16: h (u64) -> numeric key OR zstr hash
// +24: key (u32) -> zstr ptr (0 if integer key)
// +28: next (i32) -> next bucket index in hash chain (-1 if end)
const BUCKET_SIZE: usize = 32;

export let gCowSeparations: u64 = 0;
export let gPackedToHashPromotions: u64 = 0;
export let gRehashes: u64 = 0;

export function zendArrayResetCounters(): void {
  gCowSeparations = 0;
  gPackedToHashPromotions = 0;
  gRehashes = 0;
}

export function zendArrayCreate(initSize: u32, packed: bool): usize {
  let cap: u32 = 8;
  while (cap < initSize) cap <<= 1;
  const arr = arenaCalloc(ZARR_HDR_SIZE);
  store<u32>(arr, 1, 0); // refcount = 1
  store<u8>(arr, packed ? HASH_FLAG_PACKED : 0, 4);
  store<u32>(arr, cap, 8);
  store<u32>(arr, 0, 12);
  store<u32>(arr, 0, 16);
  store<i32>(arr, 0, 20);
  store<u32>(arr, cap - 1, 24);

  if (packed) {
    const data = arenaCalloc(<usize>cap * ZVAL_SIZE);
    store<u32>(arr, <u32>data, 28);
    store<u32>(arr, 0, 32);
  } else {
    const data = arenaCalloc(<usize>cap * BUCKET_SIZE);
    const hashTbl = arenaAlloc(<usize>cap * 4);
    memory.fill(hashTbl, 0xFF, <usize>cap * 4); // -1
    store<u32>(arr, <u32>data, 28);
    store<u32>(arr, <u32>hashTbl, 32);
  }
  return arr;
}

export function zendArrayClone(src: usize): usize {
  const cap = load<u32>(src, 8);
  const flags = load<u8>(src, 4);
  const packed = (flags & HASH_FLAG_PACKED) != 0;
  const dst = arenaAlloc(ZARR_HDR_SIZE);
  arenaCopy(dst, src, ZARR_HDR_SIZE);
  store<u32>(dst, 1, 0); // new refcount = 1

  const srcData = <usize>load<u32>(src, 28);
  const nUsed = load<u32>(src, 16);
  if (packed) {
    const dstData = arenaCalloc(<usize>cap * ZVAL_SIZE);
    if (nUsed > 0) {
      arenaCopy(dstData, srcData, <usize>nUsed * ZVAL_SIZE);
      for (let i: u32 = 0; i < nUsed; i++) {
        const zv = dstData + <usize>i * ZVAL_SIZE;
        if (zvalGetType(zv) == IS_ARRAY) {
          const child = zvalGetArrPtr(zv);
          store<u32>(child, load<u32>(child, 0) + 1, 0);
        }
      }
    }
    store<u32>(dst, <u32>dstData, 28);
    store<u32>(dst, 0, 32);
  } else {
    const dstData = arenaCalloc(<usize>cap * BUCKET_SIZE);
    const srcHash = <usize>load<u32>(src, 32);
    const dstHash = arenaAlloc(<usize>cap * 4);
    arenaCopy(dstHash, srcHash, <usize>cap * 4);
    if (nUsed > 0) {
      arenaCopy(dstData, srcData, <usize>nUsed * BUCKET_SIZE);
      for (let i: u32 = 0; i < nUsed; i++) {
        const zv = dstData + <usize>i * BUCKET_SIZE;
        if (zvalGetType(zv) == IS_ARRAY) {
          const child = zvalGetArrPtr(zv);
          store<u32>(child, load<u32>(child, 0) + 1, 0);
        }
      }
    }
    store<u32>(dst, <u32>dstData, 28);
    store<u32>(dst, <u32>dstHash, 32);
  }
  return dst;
}

// CoW separation helper: if zval's ZendArray has refcount > 1, clone it with bulk memory.copy.
export function zendArraySeparate(arrZval: usize): usize {
  const arr = zvalGetArrPtr(arrZval);
  const rc = load<u32>(arr, 0);
  if (rc <= 1) {
    return arr;
  }
  gCowSeparations++;
  const cloned = zendArrayClone(arr);
  store<u32>(arr, rc - 1, 0);
  store<u64>(arrZval, <u64>cloned, 8);
  return cloned;
}

function hashReindex(arr: usize): void {
  const cap = load<u32>(arr, 8);
  const mask = cap - 1;
  const nUsed = load<u32>(arr, 16);
  const data = <usize>load<u32>(arr, 28);
  const hashTbl = <usize>load<u32>(arr, 32);
  memory.fill(hashTbl, 0xFF, <usize>cap * 4);
  for (let i: u32 = 0; i < nUsed; i++) {
    const b = data + <usize>i * BUCKET_SIZE;
    if (zvalGetType(b) == IS_UNDEF) continue;
    const h = load<u64>(b, 16);
    const slot = <u32>h & mask;
    const head = load<i32>(hashTbl + <usize>slot * 4);
    store<i32>(b, head, 28);
    store<i32>(hashTbl + <usize>slot * 4, <i32>i);
  }
}

export function zendArrayConvertPackedToHash(arr: usize): void {
  if ((load<u8>(arr, 4) & HASH_FLAG_PACKED) == 0) return;
  gPackedToHashPromotions++;
  const cap = load<u32>(arr, 8);
  const nUsed = load<u32>(arr, 16);
  const oldData = <usize>load<u32>(arr, 28);

  const newData = arenaCalloc(<usize>cap * BUCKET_SIZE);
  const newHash = arenaAlloc(<usize>cap * 4);
  for (let i: u32 = 0; i < nUsed; i++) {
    const srcZv = oldData + <usize>i * ZVAL_SIZE;
    const b = newData + <usize>i * BUCKET_SIZE;
    if (zvalGetType(srcZv) != IS_UNDEF) {
      arenaCopy(b, srcZv, ZVAL_SIZE);
      store<u64>(b, <u64>i, 16);
      store<u32>(b, 0, 24);
      store<i32>(b, -1, 28);
    }
  }
  store<u8>(arr, 0, 4);
  store<u32>(arr, <u32>newData, 28);
  store<u32>(arr, <u32>newHash, 32);
  hashReindex(arr);
}

function zendArrayGrow(arr: usize): void {
  gRehashes++;
  const oldCap = load<u32>(arr, 8);
  const newCap = oldCap << 1;
  const nUsed = load<u32>(arr, 16);
  const oldData = <usize>load<u32>(arr, 28);
  const packed = (load<u8>(arr, 4) & HASH_FLAG_PACKED) != 0;

  store<u32>(arr, newCap, 8);
  store<u32>(arr, newCap - 1, 24);

  if (packed) {
    const newData = arenaCalloc(<usize>newCap * ZVAL_SIZE);
    arenaCopy(newData, oldData, <usize>nUsed * ZVAL_SIZE);
    store<u32>(arr, <u32>newData, 28);
  } else {
    const newData = arenaCalloc(<usize>newCap * BUCKET_SIZE);
    const newHash = arenaAlloc(<usize>newCap * 4);
    arenaCopy(newData, oldData, <usize>nUsed * BUCKET_SIZE);
    store<u32>(arr, <u32>newData, 28);
    store<u32>(arr, <u32>newHash, 32);
    hashReindex(arr);
  }
}

export function zendArrayIndexFind(arr: usize, idx: i64): usize {
  if (idx < 0) {
    if ((load<u8>(arr, 4) & HASH_FLAG_PACKED) != 0) return 0;
  }
  const packed = (load<u8>(arr, 4) & HASH_FLAG_PACKED) != 0;
  if (packed) {
    const nUsed = load<u32>(arr, 16);
    if (<u64>idx < <u64>nUsed) {
      const zv = <usize>load<u32>(arr, 28) + <usize>idx * ZVAL_SIZE;
      if (zvalGetType(zv) != IS_UNDEF) return zv;
    }
    return 0;
  }
  const mask = load<u32>(arr, 24);
  const h = <u64>idx;
  const hashTbl = <usize>load<u32>(arr, 32);
  const data = <usize>load<u32>(arr, 28);
  let bi = load<i32>(hashTbl + <usize>(<u32>h & mask) * 4);
  while (bi >= 0) {
    const b = data + <usize>bi * BUCKET_SIZE;
    if (load<u32>(b, 24) == 0 && load<u64>(b, 16) == h && zvalGetType(b) != IS_UNDEF) {
      return b;
    }
    bi = load<i32>(b, 28);
  }
  return 0;
}

export function zendArrayStrFind(arr: usize, zstr: usize): usize {
  if ((load<u8>(arr, 4) & HASH_FLAG_PACKED) != 0) return 0;
  const mask = load<u32>(arr, 24);
  const h = load<u64>(zstr, 0);
  const hashTbl = <usize>load<u32>(arr, 32);
  const data = <usize>load<u32>(arr, 28);
  let bi = load<i32>(hashTbl + <usize>(<u32>h & mask) * 4);
  while (bi >= 0) {
    const b = data + <usize>bi * BUCKET_SIZE;
    const bk = <usize>load<u32>(b, 24);
    if (bk != 0 && zvalGetType(b) != IS_UNDEF && zstrEquals(bk, zstr)) {
      return b;
    }
    bi = load<i32>(b, 28);
  }
  return 0;
}

export function zendArrayIndexUpdate(arr: usize, idx: i64, valZv: usize): void {
  const packed = (load<u8>(arr, 4) & HASH_FLAG_PACKED) != 0;
  if (packed) {
    const nUsed = load<u32>(arr, 16);
    if (idx >= 0 && <u64>idx == <u64>nUsed) {
      const cap = load<u32>(arr, 8);
      if (nUsed >= cap) zendArrayGrow(arr);
      const dst = <usize>load<u32>(arr, 28) + <usize>nUsed * ZVAL_SIZE;
      zvalCopyValue(dst, valZv);
      store<u32>(arr, nUsed + 1, 16);
      store<u32>(arr, load<u32>(arr, 12) + 1, 12);
      if (<i32>(idx + 1) > load<i32>(arr, 20)) {
        store<i32>(arr, <i32>(idx + 1), 20);
      }
      return;
    }
    if (idx >= 0 && <u64>idx < <u64>nUsed) {
      const dst = <usize>load<u32>(arr, 28) + <usize>idx * ZVAL_SIZE;
      const wasUndef = zvalGetType(dst) == IS_UNDEF;
      if (!wasUndef) zvalDelRef(dst);
      zvalCopyValue(dst, valZv);
      if (wasUndef) store<u32>(arr, load<u32>(arr, 12) + 1, 12);
      return;
    }
    // Non-sequential integer key: promote packed -> associative hash!
    zendArrayConvertPackedToHash(arr);
  }

  const existing = zendArrayIndexFind(arr, idx);
  if (existing != 0) {
    zvalDelRef(existing);
    zvalCopyValue(existing, valZv);
    return;
  }

  let nUsed = load<u32>(arr, 16);
  const cap = load<u32>(arr, 8);
  if (nUsed >= cap) {
    zendArrayGrow(arr);
    nUsed = load<u32>(arr, 16);
  }
  const data = <usize>load<u32>(arr, 28);
  const hashTbl = <usize>load<u32>(arr, 32);
  const mask = load<u32>(arr, 24);
  const b = data + <usize>nUsed * BUCKET_SIZE;
  zvalCopyValue(b, valZv);
  const h = <u64>idx;
  store<u64>(b, h, 16);
  store<u32>(b, 0, 24);
  const slot = <u32>h & mask;
  store<i32>(b, load<i32>(hashTbl + <usize>slot * 4), 28);
  store<i32>(hashTbl + <usize>slot * 4, <i32>nUsed);
  store<u32>(arr, nUsed + 1, 16);
  store<u32>(arr, load<u32>(arr, 12) + 1, 12);
  if (idx >= <i64>load<i32>(arr, 20)) {
    store<i32>(arr, <i32>(idx + 1), 20);
  }
}

export function zendArrayStrUpdate(arr: usize, zstr: usize, valZv: usize): void {
  if ((load<u8>(arr, 4) & HASH_FLAG_PACKED) != 0) {
    zendArrayConvertPackedToHash(arr);
  }
  const existing = zendArrayStrFind(arr, zstr);
  if (existing != 0) {
    zvalDelRef(existing);
    zvalCopyValue(existing, valZv);
    return;
  }
  let nUsed = load<u32>(arr, 16);
  const cap = load<u32>(arr, 8);
  if (nUsed >= cap) {
    zendArrayGrow(arr);
    nUsed = load<u32>(arr, 16);
  }
  const data = <usize>load<u32>(arr, 28);
  const hashTbl = <usize>load<u32>(arr, 32);
  const mask = load<u32>(arr, 24);
  const b = data + <usize>nUsed * BUCKET_SIZE;
  zvalCopyValue(b, valZv);
  const h = load<u64>(zstr, 0);
  store<u64>(b, h, 16);
  store<u32>(b, <u32>zstr, 24);
  const slot = <u32>h & mask;
  store<i32>(b, load<i32>(hashTbl + <usize>slot * 4), 28);
  store<i32>(hashTbl + <usize>slot * 4, <i32>nUsed);
  store<u32>(arr, nUsed + 1, 16);
  store<u32>(arr, load<u32>(arr, 12) + 1, 12);
}

export function zendArrayAppend(arr: usize, valZv: usize): void {
  const nextIdx = load<i32>(arr, 20);
  zendArrayIndexUpdate(arr, <i64>nextIdx, valZv);
}

export function zendArrayCount(arr: usize): u32 {
  return load<u32>(arr, 12);
}

export function zendArrayUsed(arr: usize): u32 {
  return load<u32>(arr, 16);
}

export function zendArrayIsPacked(arr: usize): bool {
  return (load<u8>(arr, 4) & HASH_FLAG_PACKED) != 0;
}

export function zendArraySlotVal(arr: usize, pos: u32): usize {
  if (zendArrayIsPacked(arr)) {
    return <usize>load<u32>(arr, 28) + <usize>pos * ZVAL_SIZE;
  }
  return <usize>load<u32>(arr, 28) + <usize>pos * BUCKET_SIZE;
}

export function zendArraySlotKeyStr(arr: usize, pos: u32): usize {
  if (zendArrayIsPacked(arr)) return 0;
  const b = <usize>load<u32>(arr, 28) + <usize>pos * BUCKET_SIZE;
  return <usize>load<u32>(b, 24);
}

export function zendArraySlotKeyInt(arr: usize, pos: u32): i64 {
  if (zendArrayIsPacked(arr)) return <i64>pos;
  const b = <usize>load<u32>(arr, 28) + <usize>pos * BUCKET_SIZE;
  return <i64>load<u64>(b, 16);
}

export function zendArrayMerge(a: usize, b: usize): usize {
  const out = zendArrayCreate(zendArrayCount(a) + zendArrayCount(b), false);
  const srcArrs: StaticArray<usize> = [a, b];
  for (let s = 0; s < 2; s++) {
    const cur = srcArrs[s];
    const nUsed = zendArrayUsed(cur);
    for (let i: u32 = 0; i < nUsed; i++) {
      const zv = zendArraySlotVal(cur, i);
      if (zvalGetType(zv) == IS_UNDEF) continue;
      const kstr = zendArraySlotKeyStr(cur, i);
      if (kstr != 0) {
        zendArrayStrUpdate(out, kstr, zv);
      } else {
        zendArrayAppend(out, zv);
      }
    }
  }
  return out;
}
