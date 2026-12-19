// QuickJS-inspired compact bytecode ISA and tagged 64-bit JSValue representation.
// Tag encoding (high 32 bits of i64):
//   0x7FFF_0000: Int32 (low 32 bits = signed i32)
//   0x7FFF_0001: Undefined / Null / Bool (low 32 bits: 0=undef, 1=null, 2=false, 3=true)
//   0x7FFF_0002: Atom String (low 32 bits = JSAtom id)
//   0x7FFF_0003: Object / Array / Closure (low 32 bits = WasmGC $objs table id)

export const TAG_INT: u64 = 0x7FFF000000000000;
export const TAG_SPEC: u64 = 0x7FFF000100000000;
export const TAG_ATOM: u64 = 0x7FFF000200000000;
export const TAG_OBJ: u64 = 0x7FFF000300000000;
export const TAG_MASK: u64 = 0xFFFFFFFF00000000;

export const VAL_UNDEFINED: u64 = TAG_SPEC | 0;
export const VAL_NULL: u64 = TAG_SPEC | 1;
export const VAL_FALSE: u64 = TAG_SPEC | 2;
export const VAL_TRUE: u64 = TAG_SPEC | 3;

@inline export function mkInt(v: i32): u64 {
  return TAG_INT | (<u64>(<u32>v));
}
@inline export function mkAtom(a: i32): u64 {
  return TAG_ATOM | (<u64>(<u32>a));
}
@inline export function mkObj(oid: i32): u64 {
  return TAG_OBJ | (<u64>(<u32>oid));
}
@inline export function mkBool(b: bool): u64 {
  return b ? VAL_TRUE : VAL_FALSE;
}
@inline export function isInt(v: u64): bool {
  return (v & TAG_MASK) == TAG_INT;
}
@inline export function isObj(v: u64): bool {
  return (v & TAG_MASK) == TAG_OBJ;
}
@inline export function isAtom(v: u64): bool {
  return (v & TAG_MASK) == TAG_ATOM;
}
@inline export function valI32(v: u64): i32 {
  return <i32>(<u32>v);
}
@inline export function isTruthy(v: u64): bool {
  const tag = v & TAG_MASK;
  if (tag == TAG_INT) return <i32>(<u32>v) != 0;
  if (tag == TAG_SPEC) return v == VAL_TRUE;
  if (tag == TAG_ATOM) return <i32>(<u32>v) != 0;
  return true;
}

// Opcodes
export const OP_NOP: u8 = 0;
export const OP_PUSH_I32: u8 = 1;    // i32
export const OP_PUSH_ATOM: u8 = 2;   // i32 atom
export const OP_UNDEFINED: u8 = 3;
export const OP_TRUE: u8 = 4;
export const OP_FALSE: u8 = 5;
export const OP_DUP: u8 = 6;
export const OP_DROP: u8 = 7;
export const OP_GET_LOC: u8 = 8;     // u16 idx
export const OP_SET_LOC: u8 = 9;     // u16 idx
export const OP_GET_UPVAL: u8 = 10;  // u16 idx
export const OP_SET_UPVAL: u8 = 11;  // u16 idx
export const OP_GET_GLOBAL: u8 = 12; // i32 atom
export const OP_SET_GLOBAL: u8 = 13; // i32 atom
export const OP_OBJECT: u8 = 14;
export const OP_ARRAY: u8 = 15;      // u16 count
export const OP_GET_FIELD: u8 = 16;  // i32 atom, u16 ic_slot
export const OP_PUT_FIELD: u8 = 17;  // i32 atom, u16 ic_slot
export const OP_GET_ELEM: u8 = 18;
export const OP_PUT_ELEM: u8 = 19;
export const OP_ADD: u8 = 20;
export const OP_SUB: u8 = 21;
export const OP_MUL: u8 = 22;
export const OP_DIV: u8 = 23;
export const OP_MOD: u8 = 24;
export const OP_BITAND: u8 = 25;
export const OP_BITOR: u8 = 26;
export const OP_BITXOR: u8 = 27;
export const OP_SHL: u8 = 28;
export const OP_SAR: u8 = 29;
export const OP_NEG: u8 = 30;
export const OP_NOT: u8 = 31;
export const OP_LT: u8 = 32;
export const OP_LE: u8 = 33;
export const OP_GT: u8 = 45;
export const OP_GE: u8 = 46;
export const OP_EQ: u8 = 34;
export const OP_NEQ: u8 = 35;
export const OP_GOTO: u8 = 36;       // i32 abs target pc
export const OP_IF_FALSE: u8 = 37;   // i32 abs target pc
export const OP_CLOSURE: u8 = 38;    // u16 fn_id, u16 n_upvals
export const OP_CALL: u8 = 39;       // u16 argc
export const OP_CALL_METHOD: u8 = 40;// i32 atom, u16 argc
export const OP_RETURN: u8 = 41;
export const OP_TRY: u8 = 42;        // i32 end_pc, i32 catch_pc
export const OP_THROW: u8 = 43;
export const OP_BIND_UPVAL: u8 = 44; // u16 idx (binds TOS into closure's upval[idx])
