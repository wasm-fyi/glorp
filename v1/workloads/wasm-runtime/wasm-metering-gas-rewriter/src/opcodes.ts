// Wasm 1.0 MVP Opcodes & Immediate / Gas Cost Schedule

export const OP_UNREACHABLE: u8 = 0x00;
export const OP_NOP: u8 = 0x01;
export const OP_BLOCK: u8 = 0x02;
export const OP_LOOP: u8 = 0x03;
export const OP_IF: u8 = 0x04;
export const OP_ELSE: u8 = 0x05;
export const OP_END: u8 = 0x0b;
export const OP_BR: u8 = 0x0c;
export const OP_BR_IF: u8 = 0x0d;
export const OP_BR_TABLE: u8 = 0x0e;
export const OP_RETURN: u8 = 0x0f;
export const OP_CALL: u8 = 0x10;
export const OP_CALL_INDIRECT: u8 = 0x11;

export const OP_DROP: u8 = 0x1a;
export const OP_SELECT: u8 = 0x1b;

export const OP_LOCAL_GET: u8 = 0x20;
export const OP_LOCAL_SET: u8 = 0x21;
export const OP_LOCAL_TEE: u8 = 0x22;
export const OP_GLOBAL_GET: u8 = 0x23;
export const OP_GLOBAL_SET: u8 = 0x24;

export const OP_I32_LOAD: u8 = 0x28;
export const OP_I32_STORE: u8 = 0x36;
export const OP_MEMORY_SIZE: u8 = 0x3f;
export const OP_MEMORY_GROW: u8 = 0x40;

export const OP_I32_CONST: u8 = 0x41;
export const OP_I64_CONST: u8 = 0x42;
export const OP_F32_CONST: u8 = 0x43;
export const OP_F64_CONST: u8 = 0x44;

export const OP_I32_EQZ: u8 = 0x45;
export const OP_I32_EQ: u8 = 0x46;
export const OP_I32_NE: u8 = 0x47;
export const OP_I32_LT_S: u8 = 0x48;
export const OP_I32_LT_U: u8 = 0x49;
export const OP_I32_GT_S: u8 = 0x4a;
export const OP_I32_GT_U: u8 = 0x4b;
export const OP_I32_LE_S: u8 = 0x4c;
export const OP_I32_LE_U: u8 = 0x4d;
export const OP_I32_GE_S: u8 = 0x4e;
export const OP_I32_GE_U: u8 = 0x4f;

export const OP_I64_EQZ: u8 = 0x50;
export const OP_I64_LT_U: u8 = 0x53;

export const OP_I32_ADD: u8 = 0x6a;
export const OP_I32_SUB: u8 = 0x6b;
export const OP_I32_MUL: u8 = 0x6c;
export const OP_I32_DIV_S: u8 = 0x6d;
export const OP_I32_DIV_U: u8 = 0x6e;
export const OP_I32_REM_S: u8 = 0x6f;
export const OP_I32_REM_U: u8 = 0x70;
export const OP_I32_AND: u8 = 0x71;
export const OP_I32_OR: u8 = 0x72;
export const OP_I32_XOR: u8 = 0x73;
export const OP_I32_SHL: u8 = 0x74;
export const OP_I32_SHR_S: u8 = 0x75;
export const OP_I32_SHR_U: u8 = 0x76;
export const OP_I32_ROTL: u8 = 0x77;
export const OP_I32_ROTR: u8 = 0x78;

export const OP_I64_ADD: u8 = 0x7c;
export const OP_I64_SUB: u8 = 0x7d;
export const OP_I64_MUL: u8 = 0x7e;

// Decodes unsigned LEB128 u32 starting at `ptr + off`, returning new offset (`< 0` on error).
// Writes decoded value to `outValPtr`.
export function readLebU32(
  buf: usize,
  off: i32,
  end: i32,
  outValPtr: usize
): i32 {
  let result: u32 = 0;
  let shift: u32 = 0;
  let cur: i32 = off;
  for (let i: i32 = 0; i < 5; i++) {
    if (cur >= end) return -1;
    const b: u8 = load<u8>(buf + <usize>cur);
    cur++;
    if (i == 4 && (b & 0xf0) != 0) return -1;
    result |= (<u32>(b & 0x7f)) << shift;
    if ((b & 0x80) == 0) {
      store<u32>(outValPtr, result);
      return cur;
    }
    shift += 7;
  }
  return -1;
}

// Decodes signed LEB128 i32 starting at `ptr + off`, returning new offset (`< 0` on error).
export function readLebS32(
  buf: usize,
  off: i32,
  end: i32,
  outValPtr: usize
): i32 {
  let result: u32 = 0;
  let shift: u32 = 0;
  let cur: i32 = off;
  for (let i: i32 = 0; i < 5; i++) {
    if (cur >= end) return -1;
    const b: u8 = load<u8>(buf + <usize>cur);
    cur++;
    result |= (<u32>(b & 0x7f)) << shift;
    shift += 7;
    if ((b & 0x80) == 0) {
      if (shift < 32 && (b & 0x40) != 0) {
        result |= (~0 << shift);
      }
      store<i32>(outValPtr, <i32>result);
      return cur;
    }
  }
  return -1;
}

// Decodes signed LEB128 i64 starting at `ptr + off`, returning new offset (`< 0` on error).
export function readLebS64(
  buf: usize,
  off: i32,
  end: i32,
  outValPtr: usize
): i32 {
  let result: u64 = 0;
  let shift: u32 = 0;
  let cur: i32 = off;
  for (let i: i32 = 0; i < 10; i++) {
    if (cur >= end) return -1;
    const b: u8 = load<u8>(buf + <usize>cur);
    cur++;
    result |= (<u64>(b & 0x7f)) << shift;
    shift += 7;
    if ((b & 0x80) == 0) {
      if (shift < 64 && (b & 0x40) != 0) {
        result |= (~<u64>0 << shift);
      }
      store<i64>(outValPtr, <i64>result);
      return cur;
    }
  }
  return -1;
}

export function writeLebU32(dst: usize, off: i32, val: u32): i32 {
  let v: u32 = val;
  let cur: i32 = off;
  do {
    let b: u8 = <u8>(v & 0x7f);
    v >>>= 7;
    if (v != 0) b |= 0x80;
    store<u8>(dst + <usize>cur, b);
    cur++;
  } while (v != 0);
  return cur;
}

export function writeLebS64(dst: usize, off: i32, val: i64): i32 {
  let v: i64 = val;
  let cur: i32 = off;
  while (true) {
    const b: u8 = <u8>(v & 0x7f);
    v >>= 7;
    const signBit: bool = (b & 0x40) != 0;
    const done: bool = (v == 0 && !signBit) || (v == -1 && signBit);
    store<u8>(dst + <usize>cur, done ? b : (b | 0x80));
    cur++;
    if (done) break;
  }
  return cur;
}

export function writeLebS32(dst: usize, off: i32, val: i32): i32 {
  return writeLebS64(dst, off, <i64>val);
}

// Deterministic blockchain-style gas cost schedule per Wasm MVP opcode
@inline
export function opcodeGasCost(op: u8): u32 {
  if (op == OP_NOP || op == OP_END || op == OP_ELSE) return 0;
  if (op == OP_UNREACHABLE) return 1;
  if (op == OP_BLOCK || op == OP_LOOP || op == OP_IF) return 2;
  if (op == OP_BR || op == OP_BR_IF || op == OP_RETURN) return 3;
  if (op == OP_BR_TABLE) return 5;
  if (op == OP_CALL) return 10;
  if (op == OP_CALL_INDIRECT) return 16;
  if (op >= OP_DROP && op <= OP_SELECT) return 1;
  if (op >= OP_LOCAL_GET && op <= OP_GLOBAL_SET) return 1;
  if (op >= OP_I32_LOAD && op <= 0x3e) return 4;
  if (op == OP_MEMORY_SIZE) return 2;
  if (op == OP_MEMORY_GROW) return 64;
  if (op >= OP_I32_CONST && op <= OP_F64_CONST) return 1;
  if (op == OP_I32_MUL || op == OP_I64_MUL) return 3;
  if (
    (op >= OP_I32_DIV_S && op <= OP_I32_REM_U) ||
    (op >= 0x7f && op <= 0x82)
  ) {
    return 8;
  }
  if (op >= 0x8b && op <= 0xa6) return 4; // floating point
  return 1;
}

// Scratch scalar slot for skipInstruction
const scratchValPtr: usize = memory.data(16);

// Advances offset past one complete Wasm MVP instruction starting at `off`.
// Returns end offset, or `< 0` on malformed encoding.
export function skipInstruction(buf: usize, off: i32, end: i32): i32 {
  if (off >= end) return -1;
  const op: u8 = load<u8>(buf + <usize>off);
  let cur: i32 = off + 1;

  if (op == OP_BLOCK || op == OP_LOOP || op == OP_IF) {
    // MVP blocktype: 0x40 (empty) or 0x7f..0x7c (single valtype) or s33 typeidx
    if (cur >= end) return -1;
    const bt: u8 = load<u8>(buf + <usize>cur);
    if (bt == 0x40 || (bt >= 0x7c && bt <= 0x7f)) {
      return cur + 1;
    }
    return readLebS64(buf, cur, end, scratchValPtr);
  }

  if (
    op == OP_BR ||
    op == OP_BR_IF ||
    op == OP_CALL ||
    (op >= OP_LOCAL_GET && op <= OP_GLOBAL_SET)
  ) {
    return readLebU32(buf, cur, end, scratchValPtr);
  }

  if (op == OP_BR_TABLE) {
    cur = readLebU32(buf, cur, end, scratchValPtr);
    if (cur < 0) return -1;
    const vecLen: u32 = load<u32>(scratchValPtr);
    if (vecLen > 1024) return -1;
    for (let i: u32 = 0; i <= vecLen; i++) {
      cur = readLebU32(buf, cur, end, scratchValPtr);
      if (cur < 0) return -1;
    }
    return cur;
  }

  if (op == OP_CALL_INDIRECT) {
    cur = readLebU32(buf, cur, end, scratchValPtr);
    if (cur < 0 || cur >= end) return -1;
    if (load<u8>(buf + <usize>cur) != 0x00) return -1;
    return cur + 1;
  }

  if (op >= OP_I32_LOAD && op <= 0x3e) {
    cur = readLebU32(buf, cur, end, scratchValPtr); // align
    if (cur < 0) return -1;
    return readLebU32(buf, cur, end, scratchValPtr); // offset
  }

  if (op == OP_MEMORY_SIZE || op == OP_MEMORY_GROW) {
    if (cur >= end || load<u8>(buf + <usize>cur) != 0x00) return -1;
    return cur + 1;
  }

  if (op == OP_I32_CONST) {
    return readLebS32(buf, cur, end, scratchValPtr);
  }
  if (op == OP_I64_CONST) {
    return readLebS64(buf, cur, end, scratchValPtr);
  }
  if (op == OP_F32_CONST) {
    return cur + 4 <= end ? cur + 4 : -1;
  }
  if (op == OP_F64_CONST) {
    return cur + 8 <= end ? cur + 8 : -1;
  }

  return cur;
}
