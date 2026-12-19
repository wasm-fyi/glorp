// R7RS Scheme Tagged Value System, Managed Cons/Vector/Closure/Env/Continuation Heap,
// Symbol Interning Table, and Wasm 3.0 Relaxed-SIMD Mark-Sweep Garbage Collector.
// Backed entirely by static `memory.data(...)` buffers so benchmark() has zero leaks
// and zero host imports.

// Value encoding (32-bit tagged word):
//   bit 0 == 1           -> 31-bit signed fixnum: (val << 1) | 1
//   bits 0..2 == 0b010   -> immediate constant:
//                            0x02 = #f, 0x0a = #t, 0x12 = '(), 0x1a = #<void>, 0x22 = #<eof>
//   bits 0..2 == 0b100   -> symbol ID: (symId << 3) | 4
//   bits 0..2 == 0b110   -> primitive ID: (primId << 3) | 6
//   bits 0..2 == 0b000   -> heap handle (handle >= 1): (handle << 3)

export const VAL_FALSE: i32 = 0x02;
export const VAL_TRUE: i32 = 0x0a;
export const VAL_NIL: i32 = 0x12;
export const VAL_VOID: i32 = 0x1a;
export const VAL_EOF: i32 = 0x22;

@inline export function makeFixnum(n: i32): i32 { return (n << 1) | 1; }
@inline export function isFixnum(v: i32): bool { return (v & 1) != 0; }
@inline export function fixnumVal(v: i32): i32 { return v >> 1; }

@inline export function makeBool(b: bool): i32 { return b ? VAL_TRUE : VAL_FALSE; }
@inline export function isTruthy(v: i32): bool { return v != VAL_FALSE; }

@inline export function makeSym(id: i32): i32 { return (id << 3) | 4; }
@inline export function isSym(v: i32): bool { return (v & 7) == 4; }
@inline export function symId(v: i32): i32 { return v >>> 3; }

@inline export function makePrim(id: i32): i32 { return (id << 3) | 6; }
@inline export function isPrim(v: i32): bool { return (v & 7) == 6; }
@inline export function primId(v: i32): i32 { return v >>> 3; }

@inline export function makeHandleVal(h: i32): i32 { return h << 3; }
@inline export function isHeapVal(v: i32): bool { return (v & 7) == 0 && v != 0; }
@inline export function heapHandle(v: i32): i32 { return v >>> 3; }

// Heap object tags
export const TAG_FREE: u8 = 0;
export const TAG_PAIR: u8 = 1;      // a = car, b = cdr
export const TAG_CLOSURE: u8 = 2;   // a = chunkId, b = envVal
export const TAG_VECTOR: u8 = 3;    // a = payloadOff, b = len
export const TAG_ENV: u8 = 4;       // a = payloadOff (slot0=parentEnv, slot1..n=vars), b = count
export const TAG_CONT: u8 = 5;      // a = payloadOff, b = totalWords (captured stack + frames + prompts)

export const MAX_CELLS: i32 = 65536;
export const PAYLOAD_WORDS: i32 = 262144; // 1 MiB
export const MAX_SYMS: i32 = 512;
export const SYM_NAME_BYTES: i32 = 16384;

// Cell table (12 bytes per cell): [0]=tag(u8), [4]=a(i32), [8]=b(i32)
const CELL_STRIDE: usize = 12;
const cellBuf: usize = memory.data(65536 * 12);
const markBuf: usize = memory.data(65536); // 1 byte per cell (16-byte aligned for v128)
const payloadBuf: usize = memory.data(262144 * 4);
const markStackBuf: usize = memory.data(65536 * 4);

// Symbol interning table
// Each symbol entry (12 bytes): [0]=nameOff(i32), [4]=nameLen(i32), [8]=hash(u32)
const symTableBuf: usize = memory.data(512 * 12);
const symCharsBuf: usize = memory.data(16384);
const symHashScratch: usize = memory.data(32); // 16-byte aligned scratch for relaxed-SIMD symbol hashing
const symSwizzlePerm: usize = memory.data(16);

// Global bindings table indexed by symbol ID (direct O(1) lookup!)
export const globalsBuf: usize = memory.data(512 * 4);
export const globalsBoundBuf: usize = memory.data(512);

let nextCell: i32 = 1;
let freeScanCursor: i32 = 1;
let payloadCursor: i32 = 0;
export let symCount: i32 = 0;
let symCharCursor: i32 = 0;

export let totalCellAllocs: i32 = 0;
export let gcCycles: i32 = 0;
export let gcReclaimedTotal: i32 = 0;

// Well-known syntax symbol IDs
export let SYM_QUOTE: i32 = 0;
export let SYM_IF: i32 = 0;
export let SYM_COND: i32 = 0;
export let SYM_ELSE: i32 = 0;
export let SYM_BEGIN: i32 = 0;
export let SYM_DEFINE: i32 = 0;
export let SYM_SET: i32 = 0;
export let SYM_LAMBDA: i32 = 0;
export let SYM_LET: i32 = 0;
export let SYM_LETSTAR: i32 = 0;
export let SYM_LETREC: i32 = 0;
export let SYM_AND: i32 = 0;
export let SYM_OR: i32 = 0;
export let SYM_CALLCC: i32 = 0;
export let SYM_CALLCC_LONG: i32 = 0;
export let SYM_GUARD: i32 = 0;
export let SYM_RAISE: i32 = 0;

export function resetHeap(): void {
  memory.fill(cellBuf, 0, 65536 * 12);
  memory.fill(markBuf, 0, 65536);
  memory.fill(symTableBuf, 0, 512 * 12);
  memory.fill(globalsBuf, 0, 512 * 4);
  memory.fill(globalsBoundBuf, 0, 512);
  nextCell = 1;
  freeScanCursor = 1;
  payloadCursor = 0;
  symCount = 0;
  symCharCursor = 0;
  totalCellAllocs = 0;
  gcCycles = 0;
  gcReclaimedTotal = 0;

  // Deterministic valid permutation indices in [0..15] for relaxed_swizzle
  for (let i: i32 = 0; i < 16; i++) {
    store<u8>(symSwizzlePerm + <usize>i, <u8>((i * 5 + 3) & 15));
  }

  // Intern core syntax keywords
  SYM_QUOTE = internStr("quote");
  SYM_IF = internStr("if");
  SYM_COND = internStr("cond");
  SYM_ELSE = internStr("else");
  SYM_BEGIN = internStr("begin");
  SYM_DEFINE = internStr("define");
  SYM_SET = internStr("set!");
  SYM_LAMBDA = internStr("lambda");
  SYM_LET = internStr("let");
  SYM_LETSTAR = internStr("let*");
  SYM_LETREC = internStr("letrec");
  SYM_AND = internStr("and");
  SYM_OR = internStr("or");
  SYM_CALLCC = internStr("call/cc");
  SYM_CALLCC_LONG = internStr("call-with-current-continuation");
  SYM_GUARD = internStr("guard");
  SYM_RAISE = internStr("raise");
}

/// Deterministic Wasm 3.0 relaxed-SIMD symbol hash using `v128.relaxed_swizzle`
/// and `i32x4.relaxed_dot_i8x16_i7x16_add_s` (all indices in 0..15, weights in 0..127).
function hashSymBytes(ptr: usize, len: i32): u32 {
  memory.fill(symHashScratch, 0, 16);
  const copyLen = len < 16 ? len : 16;
  for (let i: i32 = 0; i < copyLen; i++) {
    store<u8>(symHashScratch + <usize>i, load<u8>(ptr + <usize>i) & 0x7f);
  }
  const vec = v128.load(symHashScratch);
  const perm = v128.load(symSwizzlePerm);
  const permuted = v128.relaxed_swizzle(vec, perm);
  const weights = i8x16(3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59);
  const acc = i32x4.relaxed_dot_i8x16_i7x16_add_s(permuted, weights, v128.splat<i32>(len * 131));
  let h: u32 =
    (<u32>i32x4.extract_lane(acc, 0) * 16777619) ^
    (<u32>i32x4.extract_lane(acc, 1) * 2654435761) ^
    (<u32>i32x4.extract_lane(acc, 2) * 2246822519) ^
    (<u32>i32x4.extract_lane(acc, 3) * 3266489917);
  for (let i: i32 = 16; i < len; i++) {
    h = (h ^ <u32>load<u8>(ptr + <usize>i)) * 16777619;
  }
  return h;
}

export function internBytes(ptr: usize, len: i32): i32 {
  const h = hashSymBytes(ptr, len);
  for (let id: i32 = 0; id < symCount; id++) {
    const base = symTableBuf + <usize>(id * 12);
    if (load<u32>(base + 8) == h && load<i32>(base + 4) == len) {
      const off = load<i32>(base + 0);
      let same = true;
      for (let i: i32 = 0; i < len; i++) {
        if (load<u8>(symCharsBuf + <usize>(off + i)) != load<u8>(ptr + <usize>i)) {
          same = false;
          break;
        }
      }
      if (same) return id;
    }
  }
  const id = symCount;
  symCount++;
  const off = symCharCursor;
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(symCharsBuf + <usize>(off + i), load<u8>(ptr + <usize>i));
  }
  symCharCursor += len;
  const base = symTableBuf + <usize>(id * 12);
  store<i32>(base + 0, off);
  store<i32>(base + 4, len);
  store<u32>(base + 8, h);
  return id;
}

const strTmpBuf: usize = memory.data(128);
export function internStr(s: string): i32 {
  const len = s.length < 128 ? s.length : 128;
  for (let i: i32 = 0; i < len; i++) {
    store<u8>(strTmpBuf + <usize>i, <u8>(s.charCodeAt(i) & 0x7f));
  }
  return internBytes(strTmpBuf, len);
}

@inline export function setGlobal(id: i32, val: i32): void {
  store<i32>(globalsBuf + <usize>(id << 2), val);
  store<u8>(globalsBoundBuf + <usize>id, 1);
}
@inline export function getGlobal(id: i32): i32 {
  return load<i32>(globalsBuf + <usize>(id << 2));
}

function allocCellHandle(): i32 {
  if (nextCell < MAX_CELLS) {
    const h = nextCell;
    nextCell++;
    return h;
  }
  // Recycle swept cell handle
  for (let tries: i32 = 0; tries < MAX_CELLS - 1; tries++) {
    const h = freeScanCursor;
    freeScanCursor++;
    if (freeScanCursor >= MAX_CELLS) freeScanCursor = 1;
    if (load<u8>(cellBuf + <usize>h * CELL_STRIDE) == TAG_FREE) {
      return h;
    }
  }
  return 1;
}

export function allocPayload(words: i32): i32 {
  if (words <= 0) return 0;
  if (payloadCursor + words >= PAYLOAD_WORDS) {
    payloadCursor = 0;
  }
  const off = payloadCursor;
  payloadCursor += words;
  memory.fill(payloadBuf + <usize>(off << 2), 0, <usize>(words << 2));
  return off;
}

@inline export function payloadGet(off: i32): i32 {
  return load<i32>(payloadBuf + <usize>(off << 2));
}
@inline export function payloadSet(off: i32, val: i32): void {
  store<i32>(payloadBuf + <usize>(off << 2), val);
}
@inline export function payloadPtr(off: i32): usize {
  return payloadBuf + <usize>(off << 2);
}

export function allocPair(carVal: i32, cdrVal: i32): i32 {
  const h = allocCellHandle();
  const base = cellBuf + <usize>h * CELL_STRIDE;
  store<u8>(base + 0, TAG_PAIR);
  store<i32>(base + 4, carVal);
  store<i32>(base + 8, cdrVal);
  totalCellAllocs++;
  return makeHandleVal(h);
}

export function allocClosure(chunkId: i32, envVal: i32): i32 {
  const h = allocCellHandle();
  const base = cellBuf + <usize>h * CELL_STRIDE;
  store<u8>(base + 0, TAG_CLOSURE);
  store<i32>(base + 4, chunkId);
  store<i32>(base + 8, envVal);
  totalCellAllocs++;
  return makeHandleVal(h);
}

export function allocVector(len: i32, fillVal: i32): i32 {
  const h = allocCellHandle();
  const off = allocPayload(len);
  for (let i: i32 = 0; i < len; i++) {
    payloadSet(off + i, fillVal);
  }
  const base = cellBuf + <usize>h * CELL_STRIDE;
  store<u8>(base + 0, TAG_VECTOR);
  store<i32>(base + 4, off);
  store<i32>(base + 8, len);
  totalCellAllocs++;
  return makeHandleVal(h);
}

export function allocEnv(parentEnv: i32, slotCount: i32): i32 {
  const h = allocCellHandle();
  const off = allocPayload(slotCount + 1);
  payloadSet(off, parentEnv);
  for (let i: i32 = 0; i < slotCount; i++) {
    payloadSet(off + 1 + i, VAL_VOID);
  }
  const base = cellBuf + <usize>h * CELL_STRIDE;
  store<u8>(base + 0, TAG_ENV);
  store<i32>(base + 4, off);
  store<i32>(base + 8, slotCount);
  totalCellAllocs++;
  return makeHandleVal(h);
}

export function allocCont(totalWords: i32): i32 {
  const h = allocCellHandle();
  const off = allocPayload(totalWords);
  const base = cellBuf + <usize>h * CELL_STRIDE;
  store<u8>(base + 0, TAG_CONT);
  store<i32>(base + 4, off);
  store<i32>(base + 8, totalWords);
  totalCellAllocs++;
  return makeHandleVal(h);
}

@inline export function cellTag(v: i32): u8 {
  if (!isHeapVal(v)) return TAG_FREE;
  return load<u8>(cellBuf + <usize>heapHandle(v) * CELL_STRIDE);
}
@inline export function cellA(v: i32): i32 {
  return load<i32>(cellBuf + <usize>heapHandle(v) * CELL_STRIDE + 4);
}
@inline export function cellB(v: i32): i32 {
  return load<i32>(cellBuf + <usize>heapHandle(v) * CELL_STRIDE + 8);
}
@inline export function setCellA(v: i32, a: i32): void {
  store<i32>(cellBuf + <usize>heapHandle(v) * CELL_STRIDE + 4, a);
}
@inline export function setCellB(v: i32, b: i32): void {
  store<i32>(cellBuf + <usize>heapHandle(v) * CELL_STRIDE + 8, b);
}

@inline export function isPair(v: i32): bool { return cellTag(v) == TAG_PAIR; }
@inline export function isClosure(v: i32): bool { return cellTag(v) == TAG_CLOSURE; }
@inline export function isVector(v: i32): bool { return cellTag(v) == TAG_VECTOR; }
@inline export function isCont(v: i32): bool { return cellTag(v) == TAG_CONT; }

@inline export function car(v: i32): i32 { return cellA(v); }
@inline export function cdr(v: i32): i32 { return cellB(v); }
@inline export function setCar(v: i32, x: i32): void { setCellA(v, x); }
@inline export function setCdr(v: i32, x: i32): void { setCellB(v, x); }

@inline export function envParent(envVal: i32): i32 { return payloadGet(cellA(envVal)); }
@inline export function envGet(envVal: i32, slot: i32): i32 { return payloadGet(cellA(envVal) + 1 + slot); }
@inline export function envSet(envVal: i32, slot: i32, val: i32): void { payloadSet(cellA(envVal) + 1 + slot, val); }

@inline export function vecLen(v: i32): i32 { return cellB(v); }
@inline export function vecGet(v: i32, idx: i32): i32 { return payloadGet(cellA(v) + idx); }
@inline export function vecSet(v: i32, idx: i32, val: i32): void { payloadSet(cellA(v) + idx, val); }

export function deepEqual(a: i32, b: i32): bool {
  if (a == b) return true;
  if (!isHeapVal(a) || !isHeapVal(b)) return false;
  const ta = cellTag(a);
  if (ta != cellTag(b)) return false;
  if (ta == TAG_PAIR) {
    return deepEqual(car(a), car(b)) && deepEqual(cdr(a), cdr(b));
  }
  if (ta == TAG_VECTOR) {
    const n = vecLen(a);
    if (n != vecLen(b)) return false;
    for (let i: i32 = 0; i < n; i++) {
      if (!deepEqual(vecGet(a, i), vecGet(b, i))) return false;
    }
    return true;
  }
  return false;
}

/// Mark-and-sweep GC tracing all live Scheme objects (pairs, closures, envs,
/// vectors, captured continuations) and sweeping markBuf with Wasm 3.0 relaxed-SIMD!
export function collectGarbage(
  stackPtr: usize,
  sp: i32,
  envVal: i32,
  frameEnvBuf: usize,
  fp: i32,
  constPoolPtr: usize,
  constPoolLen: i32
): i32 {
  gcCycles++;
  memory.fill(markBuf, 0, <usize>nextCell);

  let msTop: i32 = 0;

  // Helper inline mark pusher via loop over root arrays
  for (let i: i32 = 0; i < symCount; i++) {
    if (load<u8>(globalsBoundBuf + <usize>i) != 0) {
      const v = load<i32>(globalsBuf + <usize>(i << 2));
      if (isHeapVal(v)) {
        const h = heapHandle(v);
        if (h > 0 && h < nextCell && load<u8>(markBuf + <usize>h) == 0) {
          store<u8>(markBuf + <usize>h, 1);
          store<i32>(markStackBuf + <usize>(msTop << 2), h);
          msTop++;
        }
      }
    }
  }
  for (let i: i32 = 0; i < sp; i++) {
    const v = load<i32>(stackPtr + <usize>(i << 2));
    if (isHeapVal(v)) {
      const h = heapHandle(v);
      if (h > 0 && h < nextCell && load<u8>(markBuf + <usize>h) == 0) {
        store<u8>(markBuf + <usize>h, 1);
        store<i32>(markStackBuf + <usize>(msTop << 2), h);
        msTop++;
      }
    }
  }
  for (let i: i32 = 0; i < fp; i++) {
    const v = load<i32>(frameEnvBuf + <usize>(i << 2));
    if (isHeapVal(v)) {
      const h = heapHandle(v);
      if (h > 0 && h < nextCell && load<u8>(markBuf + <usize>h) == 0) {
        store<u8>(markBuf + <usize>h, 1);
        store<i32>(markStackBuf + <usize>(msTop << 2), h);
        msTop++;
      }
    }
  }
  for (let i: i32 = 0; i < constPoolLen; i++) {
    const v = load<i32>(constPoolPtr + <usize>(i << 2));
    if (isHeapVal(v)) {
      const h = heapHandle(v);
      if (h > 0 && h < nextCell && load<u8>(markBuf + <usize>h) == 0) {
        store<u8>(markBuf + <usize>h, 1);
        store<i32>(markStackBuf + <usize>(msTop << 2), h);
        msTop++;
      }
    }
  }
  if (isHeapVal(envVal)) {
    const h = heapHandle(envVal);
    if (h > 0 && h < nextCell && load<u8>(markBuf + <usize>h) == 0) {
      store<u8>(markBuf + <usize>h, 1);
      store<i32>(markStackBuf + <usize>(msTop << 2), h);
      msTop++;
    }
  }

  // Trace managed object graph
  while (msTop > 0) {
    msTop--;
    const h = load<i32>(markStackBuf + <usize>(msTop << 2));
    const base = cellBuf + <usize>h * CELL_STRIDE;
    const tag = load<u8>(base);
    const a = load<i32>(base + 4);
    const b = load<i32>(base + 8);

    if (tag == TAG_PAIR) {
      if (isHeapVal(a)) {
        const ch = heapHandle(a);
        if (ch > 0 && ch < nextCell && load<u8>(markBuf + <usize>ch) == 0) {
          store<u8>(markBuf + <usize>ch, 1);
          store<i32>(markStackBuf + <usize>(msTop << 2), ch);
          msTop++;
        }
      }
      if (isHeapVal(b)) {
        const ch = heapHandle(b);
        if (ch > 0 && ch < nextCell && load<u8>(markBuf + <usize>ch) == 0) {
          store<u8>(markBuf + <usize>ch, 1);
          store<i32>(markStackBuf + <usize>(msTop << 2), ch);
          msTop++;
        }
      }
    } else if (tag == TAG_CLOSURE) {
      if (isHeapVal(b)) {
        const ch = heapHandle(b);
        if (ch > 0 && ch < nextCell && load<u8>(markBuf + <usize>ch) == 0) {
          store<u8>(markBuf + <usize>ch, 1);
          store<i32>(markStackBuf + <usize>(msTop << 2), ch);
          msTop++;
        }
      }
    } else if (tag == TAG_VECTOR) {
      for (let i: i32 = 0; i < b; i++) {
        const v = payloadGet(a + i);
        if (isHeapVal(v)) {
          const ch = heapHandle(v);
          if (ch > 0 && ch < nextCell && load<u8>(markBuf + <usize>ch) == 0) {
            store<u8>(markBuf + <usize>ch, 1);
            store<i32>(markStackBuf + <usize>(msTop << 2), ch);
            msTop++;
          }
        }
      }
    } else if (tag == TAG_ENV) {
      for (let i: i32 = 0; i <= b; i++) {
        const v = payloadGet(a + i);
        if (isHeapVal(v)) {
          const ch = heapHandle(v);
          if (ch > 0 && ch < nextCell && load<u8>(markBuf + <usize>ch) == 0) {
            store<u8>(markBuf + <usize>ch, 1);
            store<i32>(markStackBuf + <usize>(msTop << 2), ch);
            msTop++;
          }
        }
      }
    } else if (tag == TAG_CONT) {
      // Conservative trace of continuation snapshot words
      for (let i: i32 = 0; i < b; i++) {
        const v = payloadGet(a + i);
        if (isHeapVal(v)) {
          const ch = heapHandle(v);
          if (ch > 0 && ch < nextCell && load<u8>(markBuf + <usize>ch) == 0) {
            store<u8>(markBuf + <usize>ch, 1);
            store<i32>(markStackBuf + <usize>(msTop << 2), ch);
            msTop++;
          }
        }
      }
    }
  }

  // Vectorized live-cell count using Wasm 3.0 `i32x4.relaxed_dot_i8x16_i7x16_add_s`
  // + `v128.relaxed_laneselect` (strict 0/-1 masks -> bit-exact across V8 & Wasmtime!)
  const ones7 = v128.splat<i8>(1);
  const zeroVec = v128.splat<i8>(0);
  let liveAcc = v128.splat<i32>(0);
  const vecEnd = nextCell & ~15;
  for (let i: i32 = 0; i < vecEnd; i += 16) {
    const rawMarks = v128.load(markBuf + <usize>i);
    const mask = i8x16.ne(rawMarks, zeroVec);
    const norm = v128.relaxed_laneselect<i8>(ones7, zeroVec, mask);
    liveAcc = i32x4.relaxed_dot_i8x16_i7x16_add_s(norm, ones7, liveAcc);
  }
  let liveCount: i32 =
    i32x4.extract_lane(liveAcc, 0) +
    i32x4.extract_lane(liveAcc, 1) +
    i32x4.extract_lane(liveAcc, 2) +
    i32x4.extract_lane(liveAcc, 3);
  for (let i: i32 = vecEnd; i < nextCell; i++) {
    liveCount += <i32>load<u8>(markBuf + <usize>i);
  }

  // Sweep unreachable cells
  let reclaimed: i32 = 0;
  for (let h: i32 = 1; h < nextCell; h++) {
    const base = cellBuf + <usize>h * CELL_STRIDE;
    if (load<u8>(base) != TAG_FREE && load<u8>(markBuf + <usize>h) == 0) {
      store<u8>(base, TAG_FREE);
      reclaimed++;
    }
  }
  gcReclaimedTotal += reclaimed;
  return (reclaimed << 16) | (liveCount & 0xffff);
}
