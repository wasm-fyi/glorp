import { arenaAlloc, arenaCopy } from "./arena";

export const IS_UNDEF: u8 = 0;
export const IS_NULL: u8 = 1;
export const IS_FALSE: u8 = 2;
export const IS_TRUE: u8 = 3;
export const IS_LONG: u8 = 4;
export const IS_DOUBLE: u8 = 5;
export const IS_STRING: u8 = 6;
export const IS_ARRAY: u8 = 7;

// Zval layout in arena (16 bytes):
// +0: type (u8)
// +1: flags (u8)
// +4: aux (u32) -> strlen for IS_STRING, unused otherwise
// +8: val (u64) -> i64 for IS_LONG, f64 bits for IS_DOUBLE, ptr for IS_STRING / IS_ARRAY
export const ZVAL_SIZE: usize = 16;

// ZendString layout in arena:
// +0: hash (u64)
// +8: len (u32)
// +12: bytes[...]
export const ZSTR_HDR_SIZE: usize = 12;

export function zvalGetType(zv: usize): u8 {
  return load<u8>(zv, 0);
}

export function zvalSetUndef(zv: usize): void {
  store<u8>(zv, IS_UNDEF, 0);
  store<u64>(zv, 0, 8);
}

export function zvalSetNull(zv: usize): void {
  store<u8>(zv, IS_NULL, 0);
  store<u64>(zv, 0, 8);
}

export function zvalSetBool(zv: usize, b: bool): void {
  store<u8>(zv, b ? IS_TRUE : IS_FALSE, 0);
  store<u64>(zv, b ? 1 : 0, 8);
}

export function zvalSetLong(zv: usize, v: i64): void {
  store<u8>(zv, IS_LONG, 0);
  store<i64>(zv, v, 8);
}

export function zvalSetDouble(zv: usize, v: f64): void {
  store<u8>(zv, IS_DOUBLE, 0);
  store<f64>(zv, v, 8);
}

export function zvalSetString(zv: usize, zstr: usize): void {
  store<u8>(zv, IS_STRING, 0);
  store<u32>(zv, load<u32>(zstr, 8), 4);
  store<u64>(zv, <u64>zstr, 8);
}

export function zvalSetArray(zv: usize, zarr: usize): void {
  store<u8>(zv, IS_ARRAY, 0);
  store<u64>(zv, <u64>zarr, 8);
}

export function zvalGetLong(zv: usize): i64 {
  const t = zvalGetType(zv);
  if (t == IS_LONG) return load<i64>(zv, 8);
  if (t == IS_TRUE) return 1;
  if (t == IS_DOUBLE) return <i64>load<f64>(zv, 8);
  return 0;
}

export function zvalGetBool(zv: usize): bool {
  const t = zvalGetType(zv);
  if (t == IS_TRUE) return true;
  if (t == IS_LONG) return load<i64>(zv, 8) != 0;
  if (t == IS_DOUBLE) return load<f64>(zv, 8) != 0.0;
  if (t == IS_STRING) return load<u32>(zv, 4) > 0;
  if (t == IS_ARRAY) {
    const arr = <usize>load<u64>(zv, 8);
    return load<u32>(arr, 12) > 0; // nNumOfElements > 0
  }
  return false;
}

export function zvalGetStrPtr(zv: usize): usize {
  return <usize>load<u64>(zv, 8);
}

export function zvalGetArrPtr(zv: usize): usize {
  return <usize>load<u64>(zv, 8);
}

export function hashBytes64(ptr: usize, len: u32): u64 {
  let h: u64 = 14695981039346656037;
  for (let i: u32 = 0; i < len; i++) {
    h ^= <u64>load<u8>(ptr + i);
    h *= 1099511628211;
  }
  return h | 1; // non-zero hash
}

export function zstrAllocFromAscii(s: string): usize {
  const len = <u32>s.length;
  const ptr = arenaAlloc(ZSTR_HDR_SIZE + len);
  for (let i: u32 = 0; i < len; i++) {
    store<u8>(ptr + ZSTR_HDR_SIZE + i, <u8>s.charCodeAt(<i32>i));
  }
  const h = hashBytes64(ptr + ZSTR_HDR_SIZE, len);
  store<u64>(ptr, h, 0);
  store<u32>(ptr, len, 8);
  return ptr;
}

export function zstrConcat(a: usize, b: usize): usize {
  const la = load<u32>(a, 8);
  const lb = load<u32>(b, 8);
  const tot = la + lb;
  const ptr = arenaAlloc(ZSTR_HDR_SIZE + tot);
  if (la > 0) arenaCopy(ptr + ZSTR_HDR_SIZE, a + ZSTR_HDR_SIZE, la);
  if (lb > 0) arenaCopy(ptr + ZSTR_HDR_SIZE + la, b + ZSTR_HDR_SIZE, lb);
  const h = hashBytes64(ptr + ZSTR_HDR_SIZE, tot);
  store<u64>(ptr, h, 0);
  store<u32>(ptr, tot, 8);
  return ptr;
}

export function zstrEquals(a: usize, b: usize): bool {
  if (a == b) return true;
  const la = load<u32>(a, 8);
  const lb = load<u32>(b, 8);
  if (la != lb) return false;
  if (load<u64>(a, 0) != load<u64>(b, 0)) return false;
  for (let i: u32 = 0; i < la; i++) {
    if (load<u8>(a + ZSTR_HDR_SIZE + i) != load<u8>(b + ZSTR_HDR_SIZE + i)) {
      return false;
    }
  }
  return true;
}

export function zvalCopyValue(dst: usize, src: usize): void {
  arenaCopy(dst, src, ZVAL_SIZE);
  if (zvalGetType(dst) == IS_ARRAY) {
    const arr = zvalGetArrPtr(dst);
    const rc = load<u32>(arr, 0);
    store<u32>(arr, rc + 1, 0);
  }
}

export function zvalDelRef(zv: usize): void {
  if (zvalGetType(zv) == IS_ARRAY) {
    const arr = zvalGetArrPtr(zv);
    const rc = load<u32>(arr, 0);
    if (rc > 0) {
      store<u32>(arr, rc - 1, 0);
    }
  }
}

export function zvalAssign(dst: usize, src: usize): void {
  if (dst == src) return;
  zvalDelRef(dst);
  zvalCopyValue(dst, src);
}

export function zvalIdentical(a: usize, b: usize): bool {
  const ta = zvalGetType(a);
  const tb = zvalGetType(b);
  if (ta != tb) return false;
  if (ta == IS_NULL || ta == IS_TRUE || ta == IS_FALSE || ta == IS_UNDEF) return true;
  if (ta == IS_LONG) return load<i64>(a, 8) == load<i64>(b, 8);
  if (ta == IS_DOUBLE) return load<f64>(a, 8) == load<f64>(b, 8);
  if (ta == IS_STRING) return zstrEquals(zvalGetStrPtr(a), zvalGetStrPtr(b));
  return load<u64>(a, 8) == load<u64>(b, 8);
}

export function zvalEqual(a: usize, b: usize): bool {
  if (zvalGetType(a) == zvalGetType(b)) return zvalIdentical(a, b);
  return zvalGetLong(a) == zvalGetLong(b);
}
