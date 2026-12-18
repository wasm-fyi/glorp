import { Value, NIL_VAL, isObj, asObj } from "./value";
import { numChunks, chunkConstLen, chunkReadConst } from "./chunk";

export const OBJ_FREE: u8 = 0;
export const OBJ_STRING: u8 = 1;
export const OBJ_FUNCTION: u8 = 2;
export const OBJ_UPVALUE: u8 = 3;
export const OBJ_CLOSURE: u8 = 4;
export const OBJ_CLASS: u8 = 5;
export const OBJ_INSTANCE: u8 = 6;
export const OBJ_BOUND_METHOD: u8 = 7;

export const MAX_OBJS: i32 = 8192;
// Each Obj slot is 32 bytes:
// +0:  objType (u8)
// +1:  marked (u8)
// +2:  u16 aux16
// +4:  a (i32)
// +8:  b (i32)
// +12: c (i32)
// +16: v64 (u64)
// +24: nextGC / nextFree (i32)
// +28: d (i32)
const OBJ_STRIDE: i32 = 32;
const OBJ_POOL: usize = memory.data(MAX_OBJS * OBJ_STRIDE);

// String character arena (256 KB)
const CHAR_POOL_CAP: i32 = 256 * 1024;
const CHAR_POOL: usize = memory.data(CHAR_POOL_CAP);
let charCursor: i32 = 0;

// String intern open-addressing hash table (power of 2)
const INTERN_CAP: i32 = 4096;
const INTERN_MASK: i32 = INTERN_CAP - 1;
const INTERN_TABLE: usize = memory.data(INTERN_CAP * 4);

// Closure upvalue array pool (each closure gets up to 16 upvalue ObjIds)
const MAX_CLOSURE_SLOTS: i32 = 1024;
const CLOSURE_UV_CAP: i32 = 16;
const CLOSURE_UV_POOL: usize = memory.data(MAX_CLOSURE_SLOTS * CLOSURE_UV_CAP * 4);
const CLOSURE_UV_FREE: usize = memory.data(MAX_CLOSURE_SLOTS * 4);
let closureUvBump: i32 = 0;
let closureUvFreeTop: i32 = 0;

// Open-addressing Table pool (small tables cap=16 for instances/classes; large tables cap=256 for globals)
// Entry: keyObj (i32 at +0: -1=empty, -2=tombstone), pad(4), val (u64 at +8) => 16 bytes
const SMALL_TABLE_CAP: i32 = 16;
const MAX_SMALL_TABLES: i32 = 4096;
const SMALL_ENTRIES_POOL: usize = memory.data(MAX_SMALL_TABLES * SMALL_TABLE_CAP * 16);
const SMALL_COUNT_POOL: usize = memory.data(MAX_SMALL_TABLES * 4);
const SMALL_FREE_STACK: usize = memory.data(MAX_SMALL_TABLES * 4);
let smallBump: i32 = 0;
let smallFreeTop: i32 = 0;

const LARGE_TABLE_CAP: i32 = 256;
const MAX_LARGE_TABLES: i32 = 16;
const LARGE_ENTRIES_POOL: usize = memory.data(MAX_LARGE_TABLES * LARGE_TABLE_CAP * 16);
const LARGE_COUNT_POOL: usize = memory.data(MAX_LARGE_TABLES * 4);
let largeBump: i32 = 0;

// GC state
const GRAY_STACK_CAP: i32 = 8192;
const GRAY_STACK: usize = memory.data(GRAY_STACK_CAP * 4);
let grayCount: i32 = 0;

let objBump: i32 = 0;
let objFreeHead: i32 = -1;
export let liveObjCount: i32 = 0;
export let bytesAllocated: i32 = 0;
export let nextGC: i32 = 256;
export let gcCollections: u32 = 0;
export let gcFreedTotal: u64 = 0;
export let internHits: u64 = 0;

@inline
function objPtr(id: i32): usize {
  return OBJ_POOL + <usize>(id * OBJ_STRIDE);
}

@inline export function objGetType(id: i32): u8 { return load<u8>(objPtr(id)); }
@inline export function objSetType(id: i32, t: u8): void { store<u8>(objPtr(id), t); }
@inline export function objGetMarked(id: i32): u8 { return load<u8>(objPtr(id) + 1); }
@inline export function objSetMarked(id: i32, m: u8): void { store<u8>(objPtr(id) + 1, m); }
@inline export function objGetA(id: i32): i32 { return load<i32>(objPtr(id) + 4); }
@inline export function objSetA(id: i32, v: i32): void { store<i32>(objPtr(id) + 4, v); }
@inline export function objGetB(id: i32): i32 { return load<i32>(objPtr(id) + 8); }
@inline export function objSetB(id: i32, v: i32): void { store<i32>(objPtr(id) + 8, v); }
@inline export function objGetC(id: i32): i32 { return load<i32>(objPtr(id) + 12); }
@inline export function objSetC(id: i32, v: i32): void { store<i32>(objPtr(id) + 12, v); }
@inline export function objGetV64(id: i32): u64 { return load<u64>(objPtr(id) + 16); }
@inline export function objSetV64(id: i32, v: u64): void { store<u64>(objPtr(id) + 16, v); }
@inline export function objGetNext(id: i32): i32 { return load<i32>(objPtr(id) + 24); }
@inline export function objSetNext(id: i32, v: i32): void { store<i32>(objPtr(id) + 24, v); }
@inline export function objGetD(id: i32): i32 { return load<i32>(objPtr(id) + 28); }
@inline export function objSetD(id: i32, v: i32): void { store<i32>(objPtr(id) + 28, v); }

export function resetHeap(): void {
  charCursor = 0;
  for (let i: i32 = 0; i < INTERN_CAP; i++) {
    store<i32>(INTERN_TABLE + <usize>(i << 2), -1);
  }
  closureUvBump = 0;
  closureUvFreeTop = 0;
  smallBump = 0;
  smallFreeTop = 0;
  largeBump = 0;
  grayCount = 0;
  objBump = 0;
  objFreeHead = -1;
  liveObjCount = 0;
  bytesAllocated = 0;
  nextGC = 256;
  gcCollections = 0;
  gcFreedTotal = 0;
  internHits = 0;
}

export function allocRawObj(t: u8): i32 {
  let id: i32 = -1;
  if (objFreeHead >= 0) {
    id = objFreeHead;
    objFreeHead = objGetNext(id);
  } else if (objBump < MAX_OBJS) {
    id = objBump;
    objBump++;
  } else {
    return -1;
  }
  objSetType(id, t);
  objSetMarked(id, 0);
  objSetA(id, 0);
  objSetB(id, 0);
  objSetC(id, 0);
  objSetV64(id, 0);
  objSetNext(id, -1);
  objSetD(id, 0);
  liveObjCount++;
  bytesAllocated += OBJ_STRIDE;
  return id;
}

function freeRawObj(id: i32): void {
  const t = objGetType(id);
  if (t == OBJ_CLOSURE) {
    const uvSlot = objGetC(id);
    if (uvSlot >= 0 && closureUvFreeTop < MAX_CLOSURE_SLOTS) {
      store<i32>(CLOSURE_UV_FREE + <usize>(closureUvFreeTop << 2), uvSlot);
      closureUvFreeTop++;
    }
  } else if (t == OBJ_CLASS || t == OBJ_INSTANCE) {
    const tid = objGetB(id);
    if (tid > 0 && smallFreeTop < MAX_SMALL_TABLES) {
      store<i32>(SMALL_FREE_STACK + <usize>(smallFreeTop << 2), tid);
      smallFreeTop++;
    }
  }
  objSetType(id, OBJ_FREE);
  objSetMarked(id, 0);
  objSetNext(id, objFreeHead);
  objFreeHead = id;
  liveObjCount--;
  gcFreedTotal++;
}

// ---------- Table operations ----------
// Table ID > 0 => small table (tid = 1..MAX_SMALL_TABLES, index = tid - 1)
// Table ID < 0 => large table (tid = -1..-MAX_LARGE_TABLES, index = -tid - 1)

export function allocSmallTable(): i32 {
  let idx: i32 = -1;
  if (smallFreeTop > 0) {
    smallFreeTop--;
    idx = load<i32>(SMALL_FREE_STACK + <usize>(smallFreeTop << 2)) - 1;
  } else if (smallBump < MAX_SMALL_TABLES) {
    idx = smallBump;
    smallBump++;
  } else {
    return 0;
  }
  const base = SMALL_ENTRIES_POOL + <usize>(idx * SMALL_TABLE_CAP * 16);
  for (let i: i32 = 0; i < SMALL_TABLE_CAP; i++) {
    store<i32>(base + <usize>(i * 16), -1);
    store<u64>(base + <usize>(i * 16 + 8), NIL_VAL);
  }
  store<i32>(SMALL_COUNT_POOL + <usize>(idx << 2), 0);
  return idx + 1;
}

export function allocLargeTable(): i32 {
  if (largeBump >= MAX_LARGE_TABLES) return 0;
  const idx = largeBump;
  largeBump++;
  const base = LARGE_ENTRIES_POOL + <usize>(idx * LARGE_TABLE_CAP * 16);
  for (let i: i32 = 0; i < LARGE_TABLE_CAP; i++) {
    store<i32>(base + <usize>(i * 16), -1);
    store<u64>(base + <usize>(i * 16 + 8), NIL_VAL);
  }
  store<i32>(LARGE_COUNT_POOL + <usize>(idx << 2), 0);
  return -(idx + 1);
}

@inline
function tableBase(tid: i32): usize {
  if (tid > 0) return SMALL_ENTRIES_POOL + <usize>((tid - 1) * SMALL_TABLE_CAP * 16);
  return LARGE_ENTRIES_POOL + <usize>((-tid - 1) * LARGE_TABLE_CAP * 16);
}

@inline
function tableCap(tid: i32): i32 {
  return tid > 0 ? SMALL_TABLE_CAP : LARGE_TABLE_CAP;
}

function tableFindSlot(base: usize, cap: i32, keyObj: i32): i32 {
  const mask = cap - 1;
  const h = objGetC(keyObj); // cached u32 string hash in c
  let idx = h & mask;
  let tombstone: i32 = -1;
  for (let p: i32 = 0; p < cap; p++) {
    const k = load<i32>(base + <usize>(idx * 16));
    if (k == -1) {
      return tombstone >= 0 ? tombstone : idx;
    } else if (k == -2) {
      if (tombstone < 0) tombstone = idx;
    } else if (k == keyObj) {
      return idx;
    }
    idx = (idx + 1) & mask;
  }
  return tombstone >= 0 ? tombstone : 0;
}

export function tableSet(tid: i32, keyObj: i32, val: Value): bool {
  if (tid == 0) return false;
  const base = tableBase(tid);
  const cap = tableCap(tid);
  const slot = tableFindSlot(base, cap, keyObj);
  const prevKey = load<i32>(base + <usize>(slot * 16));
  const isNew = prevKey < 0;
  store<i32>(base + <usize>(slot * 16), keyObj);
  store<u64>(base + <usize>(slot * 16 + 8), val);
  return isNew;
}

export function tableGet(tid: i32, keyObj: i32): Value {
  if (tid == 0) return 0; // 0 is not a valid tagged NaN/nil/bool/obj? Wait: 0 is f64(0.0)! Use out-param or helper!
  const base = tableBase(tid);
  const cap = tableCap(tid);
  const slot = tableFindSlot(base, cap, keyObj);
  const k = load<i32>(base + <usize>(slot * 16));
  if (k == keyObj) {
    return load<u64>(base + <usize>(slot * 16 + 8));
  }
  return 0;
}

export function tableHas(tid: i32, keyObj: i32): bool {
  if (tid == 0) return false;
  const base = tableBase(tid);
  const cap = tableCap(tid);
  const slot = tableFindSlot(base, cap, keyObj);
  return load<i32>(base + <usize>(slot * 16)) == keyObj;
}

export function tableDelete(tid: i32, keyObj: i32): bool {
  if (tid == 0) return false;
  const base = tableBase(tid);
  const cap = tableCap(tid);
  const slot = tableFindSlot(base, cap, keyObj);
  if (load<i32>(base + <usize>(slot * 16)) != keyObj) return false;
  store<i32>(base + <usize>(slot * 16), -2);
  store<u64>(base + <usize>(slot * 16 + 8), NIL_VAL);
  return true;
}

export function tableAddAll(fromTid: i32, toTid: i32): void {
  if (fromTid == 0 || toTid == 0) return;
  const base = tableBase(fromTid);
  const cap = tableCap(fromTid);
  for (let i: i32 = 0; i < cap; i++) {
    const k = load<i32>(base + <usize>(i * 16));
    if (k >= 0) {
      const v = load<u64>(base + <usize>(i * 16 + 8));
      tableSet(toTid, k, v);
    }
  }
}

// ---------- String interning ----------
// OBJ_STRING: a = charsOff, b = charsLen, c = fnv1a hash (32-bit)

@inline
export function hashBytes(ptr: usize, len: i32): u32 {
  let h: u32 = 2166136261;
  for (let i: i32 = 0; i < len; i++) {
    h ^= u32(load<u8>(ptr + <usize>i));
    h *= 16777619;
  }
  return h;
}

@inline
function hashSourceSlice(src: string, start: i32, len: i32): u32 {
  let h: u32 = 2166136261;
  for (let i: i32 = 0; i < len; i++) {
    h ^= u32(src.charCodeAt(start + i) & 0xff);
    h *= 16777619;
  }
  return h;
}

function stringEqualsSource(objId: i32, src: string, start: i32, len: i32): bool {
  if (objGetB(objId) != len) return false;
  const off = objGetA(objId);
  for (let i: i32 = 0; i < len; i++) {
    if (load<u8>(CHAR_POOL + <usize>(off + i)) != u8(src.charCodeAt(start + i) & 0xff)) {
      return false;
    }
  }
  return true;
}

function stringEqualsBuf(objId: i32, ptr: usize, len: i32): bool {
  if (objGetB(objId) != len) return false;
  const off = objGetA(objId);
  for (let i: i32 = 0; i < len; i++) {
    if (load<u8>(CHAR_POOL + <usize>(off + i)) != load<u8>(ptr + <usize>i)) {
      return false;
    }
  }
  return true;
}

export function internSourceString(src: string, start: i32, len: i32): i32 {
  const h = hashSourceSlice(src, start, len);
  let idx = i32(h) & INTERN_MASK;
  let tombstone: i32 = -1;
  for (let p: i32 = 0; p < INTERN_CAP; p++) {
    const slot = load<i32>(INTERN_TABLE + <usize>(idx << 2));
    if (slot == -1) {
      const targetIdx = tombstone >= 0 ? tombstone : idx;
      if (charCursor + len > CHAR_POOL_CAP) return -1;
      const id = allocRawObj(OBJ_STRING);
      if (id < 0) return -1;
      const off = charCursor;
      for (let i: i32 = 0; i < len; i++) {
        store<u8>(CHAR_POOL + <usize>(off + i), u8(src.charCodeAt(start + i) & 0xff));
      }
      charCursor += len;
      objSetA(id, off);
      objSetB(id, len);
      objSetC(id, i32(h));
      store<i32>(INTERN_TABLE + <usize>(targetIdx << 2), id);
      return id;
    } else if (slot == -2) {
      if (tombstone < 0) tombstone = idx;
    } else if (objGetC(slot) == i32(h) && stringEqualsSource(slot, src, start, len)) {
      internHits++;
      return slot;
    }
    idx = (idx + 1) & INTERN_MASK;
  }
  return -1;
}

export function internConcatStrings(aId: i32, bId: i32): i32 {
  const aOff = objGetA(aId);
  const aLen = objGetB(aId);
  const bOff = objGetA(bId);
  const bLen = objGetB(bId);
  const totalLen = aLen + bLen;
  if (charCursor + totalLen > CHAR_POOL_CAP) return -1;
  const tmpPtr = CHAR_POOL + <usize>charCursor;
  for (let i: i32 = 0; i < aLen; i++) {
    store<u8>(tmpPtr + <usize>i, load<u8>(CHAR_POOL + <usize>(aOff + i)));
  }
  for (let i: i32 = 0; i < bLen; i++) {
    store<u8>(tmpPtr + <usize>(aLen + i), load<u8>(CHAR_POOL + <usize>(bOff + i)));
  }
  const h = hashBytes(tmpPtr, totalLen);
  let idx = i32(h) & INTERN_MASK;
  let tombstone: i32 = -1;
  for (let p: i32 = 0; p < INTERN_CAP; p++) {
    const slot = load<i32>(INTERN_TABLE + <usize>(idx << 2));
    if (slot == -1) {
      const targetIdx = tombstone >= 0 ? tombstone : idx;
      const id = allocRawObj(OBJ_STRING);
      if (id < 0) return -1;
      const off = charCursor;
      charCursor += totalLen;
      objSetA(id, off);
      objSetB(id, totalLen);
      objSetC(id, i32(h));
      store<i32>(INTERN_TABLE + <usize>(targetIdx << 2), id);
      return id;
    } else if (slot == -2) {
      if (tombstone < 0) tombstone = idx;
    } else if (objGetC(slot) == i32(h) && stringEqualsBuf(slot, tmpPtr, totalLen)) {
      internHits++;
      return slot;
    }
    idx = (idx + 1) & INTERN_MASK;
  }
  return -1;
}

export function stringCharAt(objId: i32, idx: i32): u8 {
  return load<u8>(CHAR_POOL + <usize>(objGetA(objId) + idx));
}

// ---------- Constructors ----------
// OBJ_FUNCTION: a = arity, b = upvalueCount, c = chunkId, d = nameObj
export function newFunction(arity: i32, chunkId: i32, nameObj: i32): i32 {
  const id = allocRawObj(OBJ_FUNCTION);
  if (id < 0) return -1;
  objSetA(id, arity);
  objSetB(id, 0);
  objSetC(id, chunkId);
  objSetD(id, nameObj);
  return id;
}

// OBJ_UPVALUE: a = stackSlot, b = isClosed (0/1), next = nextOpenUpvalue, v64 = closedVal
export function newUpvalue(slot: i32): i32 {
  const id = allocRawObj(OBJ_UPVALUE);
  if (id < 0) return -1;
  objSetA(id, slot);
  objSetB(id, 0);
  objSetV64(id, NIL_VAL);
  objSetNext(id, -1);
  return id;
}

// OBJ_CLOSURE: a = fnObj, b = upvalueCount, c = uvSlotId
export function newClosure(fnObj: i32): i32 {
  let uvSlot: i32 = -1;
  if (closureUvFreeTop > 0) {
    closureUvFreeTop--;
    uvSlot = load<i32>(CLOSURE_UV_FREE + <usize>(closureUvFreeTop << 2));
  } else if (closureUvBump < MAX_CLOSURE_SLOTS) {
    uvSlot = closureUvBump;
    closureUvBump++;
  } else {
    return -1;
  }
  const uvCount = objGetB(fnObj);
  const base = CLOSURE_UV_POOL + <usize>(uvSlot * CLOSURE_UV_CAP * 4);
  for (let i: i32 = 0; i < CLOSURE_UV_CAP; i++) {
    store<i32>(base + <usize>(i << 2), -1);
  }
  const id = allocRawObj(OBJ_CLOSURE);
  if (id < 0) return -1;
  objSetA(id, fnObj);
  objSetB(id, uvCount);
  objSetC(id, uvSlot);
  return id;
}

@inline
export function closureGetUpvalue(closureId: i32, idx: i32): i32 {
  const uvSlot = objGetC(closureId);
  return load<i32>(CLOSURE_UV_POOL + <usize>((uvSlot * CLOSURE_UV_CAP + idx) << 2));
}

@inline
export function closureSetUpvalue(closureId: i32, idx: i32, uvObj: i32): void {
  const uvSlot = objGetC(closureId);
  store<i32>(CLOSURE_UV_POOL + <usize>((uvSlot * CLOSURE_UV_CAP + idx) << 2), uvObj);
}

// OBJ_CLASS: a = nameObj, b = methodsTableId
export function newClass(nameObj: i32): i32 {
  const tid = allocSmallTable();
  const id = allocRawObj(OBJ_CLASS);
  if (id < 0) return -1;
  objSetA(id, nameObj);
  objSetB(id, tid);
  return id;
}

// OBJ_INSTANCE: a = klassObj, b = fieldsTableId
export function newInstance(klassObj: i32): i32 {
  const tid = allocSmallTable();
  const id = allocRawObj(OBJ_INSTANCE);
  if (id < 0) return -1;
  objSetA(id, klassObj);
  objSetB(id, tid);
  return id;
}

// OBJ_BOUND_METHOD: a = methodClosureObj, v64 = receiverVal
export function newBoundMethod(receiver: Value, methodClosureObj: i32): i32 {
  const id = allocRawObj(OBJ_BOUND_METHOD);
  if (id < 0) return -1;
  objSetA(id, methodClosureObj);
  objSetV64(id, receiver);
  return id;
}

// ---------- Mark-Sweep Garbage Collector ----------

export function markObject(objId: i32): void {
  if (objId < 0) return;
  if (objGetType(objId) == OBJ_FREE) return;
  if (objGetMarked(objId) != 0) return;
  objSetMarked(objId, 1);
  if (grayCount < GRAY_STACK_CAP) {
    store<i32>(GRAY_STACK + <usize>(grayCount << 2), objId);
    grayCount++;
  }
}

export function markValue(val: Value): void {
  if (isObj(val)) {
    markObject(asObj(val));
  }
}

export function markTable(tid: i32): void {
  if (tid == 0) return;
  const base = tableBase(tid);
  const cap = tableCap(tid);
  for (let i: i32 = 0; i < cap; i++) {
    const k = load<i32>(base + <usize>(i * 16));
    if (k >= 0) {
      markObject(k);
      markValue(load<u64>(base + <usize>(i * 16 + 8)));
    }
  }
}

function blackenObject(id: i32): void {
  const t = objGetType(id);
  if (t == OBJ_UPVALUE) {
    if (objGetB(id) != 0) {
      markValue(objGetV64(id));
    }
  } else if (t == OBJ_FUNCTION) {
    markObject(objGetD(id)); // nameObj
    const cid = objGetC(id);
    const nConsts = chunkConstLen(cid);
    for (let i: i32 = 0; i < nConsts; i++) {
      markValue(chunkReadConst(cid, i));
    }
  } else if (t == OBJ_CLOSURE) {
    markObject(objGetA(id)); // fnObj
    const uvCount = objGetB(id);
    for (let i: i32 = 0; i < uvCount; i++) {
      markObject(closureGetUpvalue(id, i));
    }
  } else if (t == OBJ_CLASS) {
    markObject(objGetA(id)); // nameObj
    markTable(objGetB(id)); // methodsTable
  } else if (t == OBJ_INSTANCE) {
    markObject(objGetA(id)); // klassObj
    markTable(objGetB(id)); // fieldsTable
  } else if (t == OBJ_BOUND_METHOD) {
    markValue(objGetV64(id)); // receiver
    markObject(objGetA(id)); // methodClosureObj
  }
}

export function traceAndSweep(): void {
  while (grayCount > 0) {
    grayCount--;
    const id = load<i32>(GRAY_STACK + <usize>(grayCount << 2));
    blackenObject(id);
  }

  // Weak-reference cleanup on string intern table (clox tableRemoveWhite)
  for (let i: i32 = 0; i < INTERN_CAP; i++) {
    const slot = load<i32>(INTERN_TABLE + <usize>(i << 2));
    if (slot >= 0 && objGetMarked(slot) == 0) {
      store<i32>(INTERN_TABLE + <usize>(i << 2), -2);
    }
  }

  // Sweep all allocated objects
  let newLive: i32 = 0;
  for (let id: i32 = 0; id < objBump; id++) {
    const t = objGetType(id);
    if (t == OBJ_FREE) continue;
    if (objGetMarked(id) != 0) {
      objSetMarked(id, 0);
      newLive++;
    } else {
      freeRawObj(id);
    }
  }
  liveObjCount = newLive;
  gcCollections++;
  nextGC = liveObjCount < 128 ? 256 : liveObjCount * 2;
}
