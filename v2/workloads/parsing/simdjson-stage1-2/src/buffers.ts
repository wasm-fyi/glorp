// Static linear memory buffers for zero-allocation, 100%-idempotent simdjson execution.

export const JSON_BUF_CAP: i32 = 65536;
export const JSON_BUF_PAD: i32 = 64;
export const STRUCT_IDX_CAP: i32 = 32768;
export const TAPE_CAP: i32 = 32768;
export const STR_BUF_CAP: i32 = 65536;
export const NUM_POOL_CAP: i32 = 16384;
export const STACK_CAP: i32 = 256;

// Raw JSON input buffer (+64-byte zero padding for safe 64-byte SIMD block loads)
export const JSON_BUF_PTR: usize = memory.data(JSON_BUF_CAP + JSON_BUF_PAD);

// Stage 1 output: flat u32 byte indices of every structural & pseudo-structural token
export const STRUCT_IDX_PTR: usize = memory.data(STRUCT_IDX_CAP * 4);

// Stage 2 output: flat 64-bit simdjson tape (tag in bits 56..63, payload in bits 0..55)
export const TAPE_PTR: usize = memory.data(TAPE_CAP * 8);

// Stage 2 unescaped UTF-8 string arena: [u32 byteLen][utf8 bytes...]
export const STR_BUF_PTR: usize = memory.data(STR_BUF_CAP);

// Stage 2 full 64-bit numeric payload pool (i64 / u64 / f64 bit-patterns)
export const NUM_POOL_PTR: usize = memory.data(NUM_POOL_CAP * 8);

// Stage 2 nesting stack: [tapeIndex: u32, containerKind: u32, elemCount: u32, pad: u32]
export const STACK_PTR: usize = memory.data(STACK_CAP * 16);

// Scratch query path buffer
export const QUERY_BUF_PTR: usize = memory.data(256);

@inline
export function loadJsonByte(off: i32): u8 {
  return load<u8>(JSON_BUF_PTR + <usize>off);
}

@inline
export function storeJsonByte(off: i32, b: u8): void {
  store<u8>(JSON_BUF_PTR + <usize>off, b);
}

@inline
export function loadStructIdx(i: i32): u32 {
  return load<u32>(STRUCT_IDX_PTR + (<usize>i << 2));
}

@inline
export function storeStructIdx(i: i32, pos: u32): void {
  store<u32>(STRUCT_IDX_PTR + (<usize>i << 2), pos);
}

@inline
export function loadTape(i: i32): u64 {
  return load<u64>(TAPE_PTR + (<usize>i << 3));
}

@inline
export function storeTape(i: i32, v: u64): void {
  store<u64>(TAPE_PTR + (<usize>i << 3), v);
}

@inline
export function loadNumPool(i: i32): u64 {
  return load<u64>(NUM_POOL_PTR + (<usize>i << 3));
}

@inline
export function storeNumPool(i: i32, v: u64): void {
  store<u64>(NUM_POOL_PTR + (<usize>i << 3), v);
}
