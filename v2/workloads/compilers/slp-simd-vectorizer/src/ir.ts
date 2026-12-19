// Typed SSA Scalar & SIMD128 Vector IR stored in static resettable arenas.

export const MAX_INSTS: i32 = 2048;

// Value types
export const TY_VOID: i32 = 0;
export const TY_I32: i32 = 1;
export const TY_F32: i32 = 2;
export const TY_I32X4: i32 = 3;
export const TY_F32X4: i32 = 4;

// Scalar opcodes
export const OP_NOP: i32 = 0;
export const OP_CONST_I32: i32 = 1;
export const OP_CONST_F32: i32 = 2;
export const OP_LOAD_I32: i32 = 3;
export const OP_LOAD_F32: i32 = 4;
export const OP_STORE_I32: i32 = 5;
export const OP_STORE_F32: i32 = 6;

export const OP_ADD_I32: i32 = 10;
export const OP_SUB_I32: i32 = 11;
export const OP_MUL_I32: i32 = 12;
export const OP_AND_I32: i32 = 13;
export const OP_OR_I32: i32 = 14;
export const OP_XOR_I32: i32 = 15;
export const OP_SHL_I32: i32 = 16;
export const OP_SHR_I32: i32 = 17;
export const OP_MIN_I32: i32 = 18;
export const OP_MAX_I32: i32 = 19;

export const OP_ADD_F32: i32 = 20;
export const OP_SUB_F32: i32 = 21;
export const OP_MUL_F32: i32 = 22;
export const OP_DIV_F32: i32 = 23;
export const OP_MIN_F32: i32 = 24;
export const OP_MAX_F32: i32 = 25;
export const OP_ABS_F32: i32 = 26;
export const OP_NEG_F32: i32 = 27;

export const OP_ITOF: i32 = 30;
export const OP_FTOI_SAT: i32 = 31;

// Vector simd128 opcodes
export const OP_VCONST_I32X4: i32 = 40; // lanes stored in constVecArena[imm0]
export const OP_VCONST_F32X4: i32 = 41;
export const OP_VLOAD_I32X4: i32 = 42;  // base = arg0, byteOffset = imm0
export const OP_VLOAD_F32X4: i32 = 43;
export const OP_VSTORE_I32X4: i32 = 44; // val = arg0, base = imm0, byteOffset = imm1
export const OP_VSTORE_F32X4: i32 = 45;
export const OP_VSPLAT_I32X4: i32 = 46; // scalar = arg0
export const OP_VSPLAT_F32X4: i32 = 47;
export const OP_VBUILD_I32X4: i32 = 48; // 4 scalar args: arg0, arg1, arg2, arg3
export const OP_VBUILD_F32X4: i32 = 49;
export const OP_VEXTRACT_I32: i32 = 50; // vec = arg0, lane = imm0
export const OP_VEXTRACT_F32: i32 = 51;
export const OP_VSHUFFLE_REV: i32 = 52; // vec = arg0 -> [3,2,1,0]
export const OP_VSHUFFLE_ALT: i32 = 53; // vecA = arg0, vecB = arg1 -> [a0, b1, a2, b3] (or imm0 mask)

export const OP_VADD_I32X4: i32 = 60;
export const OP_VSUB_I32X4: i32 = 61;
export const OP_VMUL_I32X4: i32 = 62;
export const OP_VAND_I32X4: i32 = 63;
export const OP_VOR_I32X4: i32 = 64;
export const OP_VXOR_I32X4: i32 = 65;
export const OP_VSHL_I32X4: i32 = 66;
export const OP_VSHR_I32X4: i32 = 67;
export const OP_VMIN_I32X4: i32 = 68;
export const OP_VMAX_I32X4: i32 = 69;

export const OP_VADD_F32X4: i32 = 70;
export const OP_VSUB_F32X4: i32 = 71;
export const OP_VMUL_F32X4: i32 = 72;
export const OP_VDIV_F32X4: i32 = 73;
export const OP_VMIN_F32X4: i32 = 74;
export const OP_VMAX_F32X4: i32 = 75;
export const OP_VABS_F32X4: i32 = 76;
export const OP_VNEG_F32X4: i32 = 77;
export const OP_VITOF_4: i32 = 80;
export const OP_VFTOI_SAT_4: i32 = 81;

// Instruction struct layout: 9 * i32 = 36 bytes per instruction
// [0] op, [1] ty, [2] arg0, [3] arg1, [4] arg2, [5] arg3, [6] imm0 (base or const), [7] imm1 (offset), [8] flags
const INST_STRIDE: usize = 36;
const IR_BUF_A_RAW: usize = memory.data(MAX_INSTS * 36 + 16);
const IR_BUF_B_RAW: usize = memory.data(MAX_INSTS * 36 + 16);
export const IR_BUF_A: usize = (IR_BUF_A_RAW + 15) & ~15;
export const IR_BUF_B: usize = (IR_BUF_B_RAW + 15) & ~15;

// Constant vector pool (up to 512 x 16-byte v128 constants)
export const MAX_VCONSTS: i32 = 512;
const VCONST_RAW: usize = memory.data(MAX_VCONSTS * 16 + 16);
export const VCONST_POOL: usize = (VCONST_RAW + 15) & ~15;

// Active IR state (supports 2 IR banks: 0 = input/working, 1 = emitted/vectorized)
export let irCount0: i32 = 0;
export let irCount1: i32 = 0;
export let vconstCount: i32 = 0;

@inline
export function irBase(bank: i32): usize {
  return bank == 0 ? IR_BUF_A : IR_BUF_B;
}

@inline
export function irLen(bank: i32): i32 {
  return bank == 0 ? irCount0 : irCount1;
}

export function irReset(bank: i32): void {
  if (bank == 0) {
    irCount0 = 0;
  } else {
    irCount1 = 0;
  }
}

export function vconstReset(): void {
  vconstCount = 0;
}

export function vconstAddI32x4(a: i32, b: i32, c: i32, d: i32): i32 {
  const idx = vconstCount;
  vconstCount = idx + 1;
  const ptr = VCONST_POOL + (<usize>idx << 4);
  store<i32>(ptr, a);
  store<i32>(ptr + 4, b);
  store<i32>(ptr + 8, c);
  store<i32>(ptr + 12, d);
  return idx;
}

@inline
export function instPtr(bank: i32, id: i32): usize {
  return irBase(bank) + <usize>id * INST_STRIDE;
}

@inline export function getOp(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id)); }
@inline export function getTy(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id) + 4); }
@inline export function getArg0(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id) + 8); }
@inline export function getArg1(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id) + 12); }
@inline export function getArg2(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id) + 16); }
@inline export function getArg3(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id) + 20); }
@inline export function getImm0(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id) + 24); }
@inline export function getImm1(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id) + 28); }
@inline export function getFlags(bank: i32, id: i32): i32 { return load<i32>(instPtr(bank, id) + 32); }

@inline export function setFlags(bank: i32, id: i32, f: i32): void {
  store<i32>(instPtr(bank, id) + 32, f);
}

export function emitInst(
  bank: i32,
  op: i32,
  ty: i32,
  arg0: i32,
  arg1: i32,
  arg2: i32,
  arg3: i32,
  imm0: i32,
  imm1: i32
): i32 {
  const id = bank == 0 ? irCount0 : irCount1;
  if (bank == 0) {
    irCount0 = id + 1;
  } else {
    irCount1 = id + 1;
  }
  const p = instPtr(bank, id);
  store<i32>(p, op);
  store<i32>(p + 4, ty);
  store<i32>(p + 8, arg0);
  store<i32>(p + 12, arg1);
  store<i32>(p + 16, arg2);
  store<i32>(p + 20, arg3);
  store<i32>(p + 24, imm0);
  store<i32>(p + 28, imm1);
  store<i32>(p + 32, 0);
  return id;
}

export function emitConstI32(bank: i32, val: i32): i32 {
  return emitInst(bank, OP_CONST_I32, TY_I32, -1, -1, -1, -1, val, 0);
}

export function emitConstF32(bank: i32, val: f32): i32 {
  return emitInst(bank, OP_CONST_F32, TY_F32, -1, -1, -1, -1, reinterpret<i32>(val), 0);
}

export function emitLoadI32(bank: i32, baseId: i32, byteOffset: i32): i32 {
  return emitInst(bank, OP_LOAD_I32, TY_I32, -1, -1, -1, -1, baseId, byteOffset);
}

export function emitLoadF32(bank: i32, baseId: i32, byteOffset: i32): i32 {
  return emitInst(bank, OP_LOAD_F32, TY_F32, -1, -1, -1, -1, baseId, byteOffset);
}

export function emitStoreI32(bank: i32, val: i32, baseId: i32, byteOffset: i32): i32 {
  return emitInst(bank, OP_STORE_I32, TY_VOID, val, -1, -1, -1, baseId, byteOffset);
}

export function emitStoreF32(bank: i32, val: i32, baseId: i32, byteOffset: i32): i32 {
  return emitInst(bank, OP_STORE_F32, TY_VOID, val, -1, -1, -1, baseId, byteOffset);
}

export function emitUnary(bank: i32, op: i32, ty: i32, a: i32): i32 {
  return emitInst(bank, op, ty, a, -1, -1, -1, 0, 0);
}

export function emitBinary(bank: i32, op: i32, ty: i32, a: i32, b: i32): i32 {
  return emitInst(bank, op, ty, a, b, -1, -1, 0, 0);
}

export function isCommutative(op: i32): bool {
  return (
    op == OP_ADD_I32 ||
    op == OP_MUL_I32 ||
    op == OP_AND_I32 ||
    op == OP_OR_I32 ||
    op == OP_XOR_I32 ||
    op == OP_MIN_I32 ||
    op == OP_MAX_I32 ||
    op == OP_ADD_F32 ||
    op == OP_MUL_F32 ||
    op == OP_MIN_F32 ||
    op == OP_MAX_F32
  );
}

export function isUnaryOp(op: i32): bool {
  return (
    op == OP_ABS_F32 ||
    op == OP_NEG_F32 ||
    op == OP_ITOF ||
    op == OP_FTOI_SAT
  );
}

export function isBinaryOp(op: i32): bool {
  return (op >= OP_ADD_I32 && op <= OP_MAX_I32) || (op >= OP_ADD_F32 && op <= OP_MAX_F32);
}

export function isScalarStore(op: i32): bool {
  return op == OP_STORE_I32 || op == OP_STORE_F32;
}

export function isScalarLoad(op: i32): bool {
  return op == OP_LOAD_I32 || op == OP_LOAD_F32;
}

export function isVectorOp(op: i32): bool {
  return op >= OP_VCONST_I32X4;
}

export function scalarToVectorOp(op: i32): i32 {
  if (op >= OP_ADD_I32 && op <= OP_MAX_I32) return OP_VADD_I32X4 + (op - OP_ADD_I32);
  if (op >= OP_ADD_F32 && op <= OP_NEG_F32) return OP_VADD_F32X4 + (op - OP_ADD_F32);
  if (op == OP_ITOF) return OP_VITOF_4;
  if (op == OP_FTOI_SAT) return OP_VFTOI_SAT_4;
  return OP_NOP;
}

export function scalarTyToVecTy(ty: i32): i32 {
  if (ty == TY_I32) return TY_I32X4;
  if (ty == TY_F32) return TY_F32X4;
  return TY_VOID;
}

export function opArity(op: i32): i32 {
  if (op == OP_CONST_I32 || op == OP_CONST_F32 || op == OP_LOAD_I32 || op == OP_LOAD_F32 ||
      op == OP_VCONST_I32X4 || op == OP_VCONST_F32X4 || op == OP_VLOAD_I32X4 || op == OP_VLOAD_F32X4 || op == OP_NOP) {
    return 0;
  }
  if (op == OP_STORE_I32 || op == OP_STORE_F32 || op == OP_VSTORE_I32X4 || op == OP_VSTORE_F32X4 ||
      op == OP_VSPLAT_I32X4 || op == OP_VSPLAT_F32X4 || op == OP_VEXTRACT_I32 || op == OP_VEXTRACT_F32 ||
      op == OP_VSHUFFLE_REV || op == OP_ABS_F32 || op == OP_NEG_F32 || op == OP_ITOF || op == OP_FTOI_SAT ||
      op == OP_VABS_F32X4 || op == OP_VNEG_F32X4 || op == OP_VITOF_4 || op == OP_VFTOI_SAT_4) {
    return 1;
  }
  if (op == OP_VBUILD_I32X4 || op == OP_VBUILD_F32X4) {
    return 4;
  }
  return 2;
}

export function hashIR(bank: i32): u64 {
  let h: u64 = 14695981039346656037;
  const n = irLen(bank);
  h = (h ^ <u64>n) * 1099511628211;
  for (let i: i32 = 0; i < n; i++) {
    const p = instPtr(bank, i);
    for (let f: i32 = 0; f < 8; f++) {
      const w = load<u32>(p + (<usize>f << 2));
      h = (h ^ <u64>w) * 1099511628211;
    }
  }
  return h;
}
