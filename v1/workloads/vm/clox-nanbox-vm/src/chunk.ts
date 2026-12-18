import { Value } from "./value";

// Bytecode opcodes (clox ISA)
export const OP_CONSTANT: u8 = 0;
export const OP_NIL: u8 = 1;
export const OP_TRUE: u8 = 2;
export const OP_FALSE: u8 = 3;
export const OP_POP: u8 = 4;
export const OP_GET_LOCAL: u8 = 5;
export const OP_SET_LOCAL: u8 = 6;
export const OP_GET_GLOBAL: u8 = 7;
export const OP_DEFINE_GLOBAL: u8 = 8;
export const OP_SET_GLOBAL: u8 = 9;
export const OP_GET_UPVALUE: u8 = 10;
export const OP_SET_UPVALUE: u8 = 11;
export const OP_GET_PROPERTY: u8 = 12;
export const OP_SET_PROPERTY: u8 = 13;
export const OP_GET_SUPER: u8 = 14;
export const OP_EQUAL: u8 = 15;
export const OP_GREATER: u8 = 16;
export const OP_LESS: u8 = 17;
export const OP_ADD: u8 = 18;
export const OP_SUBTRACT: u8 = 19;
export const OP_MULTIPLY: u8 = 20;
export const OP_DIVIDE: u8 = 21;
export const OP_NOT: u8 = 22;
export const OP_NEGATE: u8 = 23;
export const OP_PRINT: u8 = 24;
export const OP_JUMP: u8 = 25;
export const OP_JUMP_IF_FALSE: u8 = 26;
export const OP_LOOP: u8 = 27;
export const OP_CALL: u8 = 28;
export const OP_INVOKE: u8 = 29;
export const OP_SUPER_INVOKE: u8 = 30;
export const OP_CLOSURE: u8 = 31;
export const OP_CLOSE_UPVALUE: u8 = 32;
export const OP_RETURN: u8 = 33;
export const OP_CLASS: u8 = 34;
export const OP_INHERIT: u8 = 35;
export const OP_METHOD: u8 = 36;

export const MAX_CHUNKS: i32 = 96;
export const CHUNK_CODE_CAP: i32 = 1024;
export const CHUNK_CONST_CAP: i32 = 128;

const CODE_POOL: usize = memory.data(MAX_CHUNKS * CHUNK_CODE_CAP);
const LINE_POOL: usize = memory.data(MAX_CHUNKS * CHUNK_CODE_CAP * 2);
const CONST_POOL: usize = memory.data(MAX_CHUNKS * CHUNK_CONST_CAP * 8);
const CODE_LEN_PTR: usize = memory.data(MAX_CHUNKS * 4);
const CONST_LEN_PTR: usize = memory.data(MAX_CHUNKS * 4);

export let numChunks: i32 = 0;

export function resetChunks(): void {
  numChunks = 0;
}

export function allocChunk(): i32 {
  if (numChunks >= MAX_CHUNKS) return -1;
  const id = numChunks;
  numChunks++;
  store<i32>(CODE_LEN_PTR + <usize>(id << 2), 0);
  store<i32>(CONST_LEN_PTR + <usize>(id << 2), 0);
  return id;
}

@inline
export function chunkCodeLen(cid: i32): i32 {
  return load<i32>(CODE_LEN_PTR + <usize>(cid << 2));
}

@inline
export function chunkConstLen(cid: i32): i32 {
  return load<i32>(CONST_LEN_PTR + <usize>(cid << 2));
}

@inline
export function chunkReadByte(cid: i32, offset: i32): u8 {
  return load<u8>(CODE_POOL + <usize>(cid * CHUNK_CODE_CAP + offset));
}

@inline
export function chunkPatchByte(cid: i32, offset: i32, b: u8): void {
  store<u8>(CODE_POOL + <usize>(cid * CHUNK_CODE_CAP + offset), b);
}

@inline
export function chunkReadConst(cid: i32, idx: i32): Value {
  return load<u64>(CONST_POOL + <usize>((cid * CHUNK_CONST_CAP + idx) << 3));
}

export function chunkWriteByte(cid: i32, b: u8, line: i32): void {
  const len = chunkCodeLen(cid);
  if (len >= CHUNK_CODE_CAP) return;
  store<u8>(CODE_POOL + <usize>(cid * CHUNK_CODE_CAP + len), b);
  store<u16>(LINE_POOL + <usize>((cid * CHUNK_CODE_CAP + len) << 1), u16(line));
  store<i32>(CODE_LEN_PTR + <usize>(cid << 2), len + 1);
}

export function chunkAddConstant(cid: i32, val: Value): i32 {
  const len = chunkConstLen(cid);
  // Deduplicate identical small constants if already present? Keep simple append up to cap.
  if (len >= CHUNK_CONST_CAP) return 0;
  store<u64>(CONST_POOL + <usize>((cid * CHUNK_CONST_CAP + len) << 3), val);
  store<i32>(CONST_LEN_PTR + <usize>(cid << 2), len + 1);
  return len;
}
