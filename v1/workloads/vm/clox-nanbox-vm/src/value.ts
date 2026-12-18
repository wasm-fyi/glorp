// IEEE-754 NaN-boxed 64-bit Value representation (Crafting Interpreters clox)

export type Value = u64;

export const SIGN_BIT: u64 = 0x8000000000000000;
export const QNAN: u64 = 0x7ffc000000000000;

export const TAG_NIL: u64 = 1;
export const TAG_FALSE: u64 = 2;
export const TAG_TRUE: u64 = 3;

export const NIL_VAL: Value = QNAN | TAG_NIL;
export const FALSE_VAL: Value = QNAN | TAG_FALSE;
export const TRUE_VAL: Value = QNAN | TAG_TRUE;

@inline
export function boolVal(b: bool): Value {
  return b ? TRUE_VAL : FALSE_VAL;
}

@inline
export function numberVal(n: f64): Value {
  return reinterpret<u64>(n);
}

@inline
export function objVal(objId: i32): Value {
  return SIGN_BIT | QNAN | u64(u32(objId));
}

@inline
export function isBool(v: Value): bool {
  return (v | 1) == TRUE_VAL;
}

@inline
export function isNil(v: Value): bool {
  return v == NIL_VAL;
}

@inline
export function isNumber(v: Value): bool {
  return (v & QNAN) != QNAN;
}

@inline
export function isObj(v: Value): bool {
  return (v & (QNAN | SIGN_BIT)) == (QNAN | SIGN_BIT);
}

@inline
export function asBool(v: Value): bool {
  return v == TRUE_VAL;
}

@inline
export function asNumber(v: Value): f64 {
  return reinterpret<f64>(v);
}

@inline
export function asObj(v: Value): i32 {
  return i32(v & 0xffffffff);
}

@inline
export function isFalsey(v: Value): bool {
  return v == NIL_VAL || v == FALSE_VAL;
}

@inline
export function valuesEqual(a: Value, b: Value): bool {
  if (isNumber(a) && isNumber(b)) {
    return asNumber(a) == asNumber(b);
  }
  return a == b;
}
