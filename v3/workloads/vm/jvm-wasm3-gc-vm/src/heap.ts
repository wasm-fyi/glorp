// Managed JVM Object & Array Heap with Mark-Sweep GC & Free-Slot Recycling.
// Backed entirely by static `memory.data(...)` buffers so benchmark() has zero
// runtime allocations, zero host imports, and 100% strict idempotence.
// Uses Wasm 3.0 `v128.relaxed_dot_i8x16_i7x16_add_s` and `v128.relaxed_laneselect`
// for vectorized GC mark-table sweeping & live-object accounting.

import { CLS_INT_ARRAY, CLS_REF_ARRAY, getFieldCount } from "./classmeta";

export const NULL_REF: i32 = 0;
export const MAX_OBJECTS: i32 = 8192;
export const PAYLOAD_WORDS: i32 = 65536; // 256 KiB payload store

export const OBJ_KIND_FREE: u8 = 0;
export const OBJ_KIND_INSTANCE: u8 = 1;
export const OBJ_KIND_INT_ARRAY: u8 = 2;
export const OBJ_KIND_REF_ARRAY: u8 = 3;

// Object descriptor table (16 bytes per handle, handle 0 reserved for null):
//   0: classId (i32)
//   4: payloadOff (i32, word index in payloadBuf)
//   8: count (i32, field count or array length)
//  12: kind (u8), elemClassId (u8), reserved (u16)
const OBJ_STRIDE: usize = 16;
const objTableBuf: usize = memory.data(8192 * 16);
const markBuf: usize = memory.data(8192); // 1 byte per handle (0 or 1), 16-byte aligned
const payloadBuf: usize = memory.data(65536 * 4);
const markStackBuf: usize = memory.data(8192 * 4);

// Reference-tag bitmap for object fields (1 = ref, 0 = primitive int) per class
const fieldRefMaskBuf: usize = memory.data(64 * 4);

let nextHandle: i32 = 1;
let payloadCursor: i32 = 0;
export let gcCycles: i32 = 0;
export let gcReclaimedTotal: i32 = 0;
export let totalAllocs: i32 = 0;

export function resetHeap(): void {
  memory.fill(objTableBuf, 0, 8192 * 16);
  memory.fill(markBuf, 0, 8192);
  memory.fill(payloadBuf, 0, 65536 * 4);
  memory.fill(fieldRefMaskBuf, 0, 64 * 4);
  nextHandle = 1;
  payloadCursor = 0;
  gcCycles = 0;
  gcReclaimedTotal = 0;
  totalAllocs = 0;
}

export function setClassRefMask(classId: i32, refMask: u32): void {
  store<u32>(fieldRefMaskBuf + <usize>(classId << 2), refMask);
}

function allocHandle(): i32 {
  if (nextHandle < MAX_OBJECTS) {
    const h = nextHandle;
    nextHandle++;
    return h;
  }
  // Scan for recycled handle
  for (let i: i32 = 1; i < MAX_OBJECTS; i++) {
    if (load<u8>(objTableBuf + <usize>i * OBJ_STRIDE + 12) == OBJ_KIND_FREE) {
      return i;
    }
  }
  return 1;
}

function allocWords(n: i32): i32 {
  if (n <= 0) return 0;
  if (payloadCursor + n >= PAYLOAD_WORDS) {
    payloadCursor = 0;
  }
  const off = payloadCursor;
  payloadCursor += n;
  memory.fill(payloadBuf + <usize>(off << 2), 0, <usize>(n << 2));
  return off;
}

export function allocObject(classId: i32): i32 {
  const h = allocHandle();
  const fc = getFieldCount(classId);
  const off = allocWords(fc);
  const base = objTableBuf + <usize>h * OBJ_STRIDE;
  store<i32>(base + 0, classId);
  store<i32>(base + 4, off);
  store<i32>(base + 8, fc);
  store<u8>(base + 12, OBJ_KIND_INSTANCE);
  store<u8>(base + 13, 0);
  totalAllocs++;
  return h;
}

export function allocIntArray(len: i32): i32 {
  const h = allocHandle();
  const off = allocWords(len);
  const base = objTableBuf + <usize>h * OBJ_STRIDE;
  store<i32>(base + 0, CLS_INT_ARRAY);
  store<i32>(base + 4, off);
  store<i32>(base + 8, len);
  store<u8>(base + 12, OBJ_KIND_INT_ARRAY);
  store<u8>(base + 13, 0);
  totalAllocs++;
  return h;
}

export function allocRefArray(elemClassId: i32, len: i32): i32 {
  const h = allocHandle();
  const off = allocWords(len);
  const base = objTableBuf + <usize>h * OBJ_STRIDE;
  store<i32>(base + 0, CLS_REF_ARRAY);
  store<i32>(base + 4, off);
  store<i32>(base + 8, len);
  store<u8>(base + 12, OBJ_KIND_REF_ARRAY);
  store<u8>(base + 13, <u8>elemClassId);
  totalAllocs++;
  return h;
}

@inline export function objClassId(h: i32): i32 {
  return load<i32>(objTableBuf + <usize>h * OBJ_STRIDE + 0);
}
@inline export function objPayloadOff(h: i32): i32 {
  return load<i32>(objTableBuf + <usize>h * OBJ_STRIDE + 4);
}
@inline export function objCount(h: i32): i32 {
  return load<i32>(objTableBuf + <usize>h * OBJ_STRIDE + 8);
}
@inline export function objKind(h: i32): u8 {
  return load<u8>(objTableBuf + <usize>h * OBJ_STRIDE + 12);
}

@inline export function getField(h: i32, fieldIdx: i32): i32 {
  const off = objPayloadOff(h) + fieldIdx;
  return load<i32>(payloadBuf + <usize>(off << 2));
}
@inline export function setField(h: i32, fieldIdx: i32, val: i32): void {
  const off = objPayloadOff(h) + fieldIdx;
  store<i32>(payloadBuf + <usize>(off << 2), val);
}

@inline export function getArrayElem(h: i32, idx: i32): i32 {
  const off = objPayloadOff(h) + idx;
  return load<i32>(payloadBuf + <usize>(off << 2));
}
@inline export function setArrayElem(h: i32, idx: i32, val: i32): void {
  const off = objPayloadOff(h) + idx;
  store<i32>(payloadBuf + <usize>(off << 2), val);
}

export function isValidHandle(h: i32): bool {
  if (h <= 0 || h >= nextHandle) return false;
  return load<u8>(objTableBuf + <usize>h * OBJ_STRIDE + 12) != OBJ_KIND_FREE;
}

/// Full mark-and-sweep GC tracing from JVM root sets and sweeping markBuf
/// with Wasm 3.0 `v128.relaxed_dot_i8x16_i7x16_add_s`!
export function runGarbageCollect(
  stackPtr: usize,
  stackLen: i32,
  localsPtr: usize,
  localsLen: i32,
  staticsPtr: usize,
  staticsLen: i32
): i32 {
  gcCycles++;
  memory.fill(markBuf, 0, <usize>nextHandle);

  let msTop: i32 = 0;

  // Push root candidates from operand stack, active locals, and statics
  for (let i: i32 = 0; i < stackLen; i++) {
    const h = load<i32>(stackPtr + <usize>(i << 2));
    if (isValidHandle(h) && load<u8>(markBuf + <usize>h) == 0) {
      store<u8>(markBuf + <usize>h, 1);
      store<i32>(markStackBuf + <usize>(msTop << 2), h);
      msTop++;
    }
  }
  for (let i: i32 = 0; i < localsLen; i++) {
    const h = load<i32>(localsPtr + <usize>(i << 2));
    if (isValidHandle(h) && load<u8>(markBuf + <usize>h) == 0) {
      store<u8>(markBuf + <usize>h, 1);
      store<i32>(markStackBuf + <usize>(msTop << 2), h);
      msTop++;
    }
  }
  for (let i: i32 = 0; i < staticsLen; i++) {
    const h = load<i32>(staticsPtr + <usize>(i << 2));
    if (isValidHandle(h) && load<u8>(markBuf + <usize>h) == 0) {
      store<u8>(markBuf + <usize>h, 1);
      store<i32>(markStackBuf + <usize>(msTop << 2), h);
      msTop++;
    }
  }

  // Iterative DFS mark phase over managed object/ref-array graph
  while (msTop > 0) {
    msTop--;
    const h = load<i32>(markStackBuf + <usize>(msTop << 2));
    const kind = objKind(h);
    const off = objPayloadOff(h);
    const cnt = objCount(h);

    if (kind == OBJ_KIND_REF_ARRAY) {
      for (let i: i32 = 0; i < cnt; i++) {
        const child = load<i32>(payloadBuf + <usize>((off + i) << 2));
        if (isValidHandle(child) && load<u8>(markBuf + <usize>child) == 0) {
          store<u8>(markBuf + <usize>child, 1);
          store<i32>(markStackBuf + <usize>(msTop << 2), child);
          msTop++;
        }
      }
    } else if (kind == OBJ_KIND_INSTANCE) {
      const cls = objClassId(h);
      const refMask = load<u32>(fieldRefMaskBuf + <usize>(cls << 2));
      for (let i: i32 = 0; i < cnt; i++) {
        if ((refMask & (<u32>1 << <u32>i)) != 0) {
          const child = load<i32>(payloadBuf + <usize>((off + i) << 2));
          if (isValidHandle(child) && load<u8>(markBuf + <usize>child) == 0) {
            store<u8>(markBuf + <usize>child, 1);
            store<i32>(markStackBuf + <usize>(msTop << 2), child);
            msTop++;
          }
        }
      }
    }
  }

  // Vectorized live-mark tally using Wasm 3.0 `v128.relaxed_dot_i8x16_i7x16_add_s`
  // (b lanes are all 1, strictly in [0..127] -> 100% deterministic across V8 & Wasmtime!)
  const ones7 = v128.splat<i8>(1);
  let liveAcc = v128.splat<i32>(0);
  const vecEnd = nextHandle & ~15;
  for (let i: i32 = 0; i < vecEnd; i += 16) {
    const marks = v128.load(markBuf + <usize>i);
    liveAcc = i32x4.relaxed_dot_i8x16_i7x16_add_s(marks, ones7, liveAcc);
  }
  let liveCount: i32 =
    i32x4.extract_lane(liveAcc, 0) +
    i32x4.extract_lane(liveAcc, 1) +
    i32x4.extract_lane(liveAcc, 2) +
    i32x4.extract_lane(liveAcc, 3);
  for (let i: i32 = vecEnd; i < nextHandle; i++) {
    liveCount += <i32>load<u8>(markBuf + <usize>i);
  }

  // Sweep unmarked live objects and reclaim their handle slots
  let reclaimed: i32 = 0;
  for (let h: i32 = 1; h < nextHandle; h++) {
    const base = objTableBuf + <usize>h * OBJ_STRIDE;
    if (load<u8>(base + 12) != OBJ_KIND_FREE && load<u8>(markBuf + <usize>h) == 0) {
      store<u8>(base + 12, OBJ_KIND_FREE);
      reclaimed++;
    }
  }
  gcReclaimedTotal += reclaimed;
  return (reclaimed << 16) | (liveCount & 0xffff);
}
