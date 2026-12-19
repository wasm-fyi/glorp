// Static-arena Zig-style comptime IR (ZIR/AIR subset) & concrete evaluator.

export const MAX_BLOCKS: i32 = 32;
export const MAX_INSTS: i32 = 192;
export const MAX_BLK_INSTS: i32 = 32;

// Opcodes
export const OP_NOP: i32 = 0;
export const OP_CONST_INT: i32 = 1;
export const OP_CONST_BOOL: i32 = 2;
export const OP_ARG: i32 = 3;
export const OP_ADD: i32 = 4;
export const OP_SUB: i32 = 5;
export const OP_MUL: i32 = 6;
export const OP_DIV: i32 = 7;
export const OP_SHL: i32 = 8;
export const OP_SHR: i32 = 9;
export const OP_BAND: i32 = 10;
export const OP_BOR: i32 = 11;
export const OP_BXOR: i32 = 12;
export const OP_SEXT8: i32 = 13;
export const OP_SEXT16: i32 = 14;
export const OP_CMP_EQ: i32 = 15;
export const OP_CMP_LT: i32 = 16;
export const OP_STRUCT_INIT: i32 = 17;  // { field0: lhs, field1: rhs }
export const OP_STRUCT_FIELD: i32 = 18; // imm0 = field index (0 or 1)
export const OP_TYPE_INFO: i32 = 19;    // imm0 = typeId, imm1 = query (0=size, 1=align)
export const OP_SELECT: i32 = 20;       // op0 ? op1 : op2 (comptime branch fold)
export const OP_PHI: i32 = 21;          // (lhs from pred0, rhs from pred1)
export const OP_JMP: i32 = 22;          // unconditional jump to imm0
export const OP_COND_BR: i32 = 23;      // if lhs != 0 -> imm0 else imm1
export const OP_RET: i32 = 24;          // return lhs

// SoA Instruction Tables in static memory.data
const instOpPtr: usize = memory.data(MAX_INSTS * 4);
const instLhsPtr: usize = memory.data(MAX_INSTS * 4);
const instRhsPtr: usize = memory.data(MAX_INSTS * 4);
const instExtraPtr: usize = memory.data(MAX_INSTS * 4);
const instImm0Ptr: usize = memory.data(MAX_INSTS * 8);
const instImm1Ptr: usize = memory.data(MAX_INSTS * 4);
const instBlkPtr: usize = memory.data(MAX_INSTS * 4);

// Basic block metadata
const blkStartPtr: usize = memory.data(MAX_BLOCKS * 4);
const blkCountPtr: usize = memory.data(MAX_BLOCKS * 4);
const blkInstsPtr: usize = memory.data(MAX_BLOCKS * MAX_BLK_INSTS * 4);
const blkAlivePtr: usize = memory.data(MAX_BLOCKS);
const blkPred0Ptr: usize = memory.data(MAX_BLOCKS * 4);
const blkPred1Ptr: usize = memory.data(MAX_BLOCKS * 4);

// Concrete runtime evaluation buffers (packed {f0, f1} pairs)
const evalVal0Ptr: usize = memory.data(MAX_INSTS * 8);
const evalVal1Ptr: usize = memory.data(MAX_INSTS * 8);
const argsBufPtr: usize = memory.data(16 * 8);

export let numInsts: i32 = 0;
export let numBlocks: i32 = 0;

export function resetIR(): void {
  numInsts = 0;
  numBlocks = 0;
}

@inline export function getInstOp(i: i32): i32 { return load<i32>(instOpPtr + (<usize>i << 2)); }
@inline export function setInstOp(i: i32, v: i32): void { store<i32>(instOpPtr + (<usize>i << 2), v); }

@inline export function getInstLhs(i: i32): i32 { return load<i32>(instLhsPtr + (<usize>i << 2)); }
@inline export function setInstLhs(i: i32, v: i32): void { store<i32>(instLhsPtr + (<usize>i << 2), v); }

@inline export function getInstRhs(i: i32): i32 { return load<i32>(instRhsPtr + (<usize>i << 2)); }
@inline export function setInstRhs(i: i32, v: i32): void { store<i32>(instRhsPtr + (<usize>i << 2), v); }

@inline export function getInstExtra(i: i32): i32 { return load<i32>(instExtraPtr + (<usize>i << 2)); }
@inline export function setInstExtra(i: i32, v: i32): void { store<i32>(instExtraPtr + (<usize>i << 2), v); }

@inline export function getInstImm0(i: i32): i64 { return load<i64>(instImm0Ptr + (<usize>i << 3)); }
@inline export function setInstImm0(i: i32, v: i64): void { store<i64>(instImm0Ptr + (<usize>i << 3), v); }

@inline export function getInstImm1(i: i32): i32 { return load<i32>(instImm1Ptr + (<usize>i << 2)); }
@inline export function setInstImm1(i: i32, v: i32): void { store<i32>(instImm1Ptr + (<usize>i << 2), v); }

@inline export function getInstBlk(i: i32): i32 { return load<i32>(instBlkPtr + (<usize>i << 2)); }

@inline export function getBlkCount(b: i32): i32 { return load<i32>(blkCountPtr + (<usize>b << 2)); }
@inline export function setBlkCount(b: i32, v: i32): void { store<i32>(blkCountPtr + (<usize>b << 2), v); }

@inline export function getBlkInst(b: i32, idx: i32): i32 {
  return load<i32>(blkInstsPtr + (<usize>(b * MAX_BLK_INSTS + idx) << 2));
}
@inline export function setBlkInst(b: i32, idx: i32, inst: i32): void {
  store<i32>(blkInstsPtr + (<usize>(b * MAX_BLK_INSTS + idx) << 2), inst);
}

@inline export function isBlkAlive(b: i32): bool { return load<u8>(blkAlivePtr + <usize>b) != 0; }
@inline export function setBlkAlive(b: i32, alive: bool): void { store<u8>(blkAlivePtr + <usize>b, alive ? 1 : 0); }

@inline export function getBlkPred0(b: i32): i32 { return load<i32>(blkPred0Ptr + (<usize>b << 2)); }
@inline export function setBlkPred0(b: i32, p: i32): void { store<i32>(blkPred0Ptr + (<usize>b << 2), p); }

@inline export function getBlkPred1(b: i32): i32 { return load<i32>(blkPred1Ptr + (<usize>b << 2)); }
@inline export function setBlkPred1(b: i32, p: i32): void { store<i32>(blkPred1Ptr + (<usize>b << 2), p); }

export function newBlock(pred0: i32 = -1, pred1: i32 = -1): i32 {
  const b = numBlocks++;
  store<i32>(blkCountPtr + (<usize>b << 2), 0);
  store<i32>(blkStartPtr + (<usize>b << 2), 0);
  store<u8>(blkAlivePtr + <usize>b, 1);
  store<i32>(blkPred0Ptr + (<usize>b << 2), pred0);
  store<i32>(blkPred1Ptr + (<usize>b << 2), pred1);
  return b;
}

export function emit(
  blk: i32,
  op: i32,
  lhs: i32 = -1,
  rhs: i32 = -1,
  extra: i32 = -1,
  imm0: i64 = 0,
  imm1: i32 = 0
): i32 {
  const id = numInsts++;
  store<i32>(instOpPtr + (<usize>id << 2), op);
  store<i32>(instLhsPtr + (<usize>id << 2), lhs);
  store<i32>(instRhsPtr + (<usize>id << 2), rhs);
  store<i32>(instExtraPtr + (<usize>id << 2), extra);
  store<i64>(instImm0Ptr + (<usize>id << 3), imm0);
  store<i32>(instImm1Ptr + (<usize>id << 2), imm1);
  store<i32>(instBlkPtr + (<usize>id << 2), blk);

  const cnt = getBlkCount(blk);
  setBlkInst(blk, cnt, id);
  setBlkCount(blk, cnt + 1);
  return id;
}

export function queryTypeInfo(typeId: i32, queryKind: i32): i64 {
  // Zig-like @sizeOf / @alignOf descriptor table:
  // 0=u8(1,1), 1=u16(2,2), 2=u32(4,4), 3=u64(8,8), 4=PackedVec4(16,16), 5=HeaderStruct(24,8)
  if (typeId == 0) return 1;
  if (typeId == 1) return 2;
  if (typeId == 2) return 4;
  if (typeId == 3) return 8;
  if (typeId == 4) return 16;
  return queryKind == 0 ? 24 : 8;
}

export function setRuntimeArg(idx: i32, val: i64): void {
  store<i64>(argsBufPtr + (<usize>idx << 3), val);
}

// Concrete interpreter over basic blocks to verify semantic equivalence pre/post folding.
export function evalConcrete(): i64 {
  let curBlk: i32 = 0;
  let prevBlk: i32 = -1;
  let steps: i32 = 0;

  while (curBlk >= 0 && steps < 256) {
    steps++;
    const cnt = getBlkCount(curBlk);
    let nextBlk: i32 = -1;

    for (let k: i32 = 0; k < cnt; k++) {
      const id = getBlkInst(curBlk, k);
      const op = getInstOp(id);
      const lhs = getInstLhs(id);
      const rhs = getInstRhs(id);
      const extra = getInstExtra(id);
      const imm0 = getInstImm0(id);
      const imm1 = getInstImm1(id);

      const a0: i64 = lhs >= 0 ? load<i64>(evalVal0Ptr + (<usize>lhs << 3)) : 0;
      const a1: i64 = lhs >= 0 ? load<i64>(evalVal1Ptr + (<usize>lhs << 3)) : 0;
      const b0: i64 = rhs >= 0 ? load<i64>(evalVal0Ptr + (<usize>rhs << 3)) : 0;
      const b1: i64 = rhs >= 0 ? load<i64>(evalVal1Ptr + (<usize>rhs << 3)) : 0;

      let r0: i64 = 0;
      let r1: i64 = 0;

      if (op == OP_NOP) {
        continue;
      } else if (op == OP_CONST_INT || op == OP_CONST_BOOL) {
        r0 = imm0;
      } else if (op == OP_ARG) {
        r0 = load<i64>(argsBufPtr + (<usize>imm0 << 3));
      } else if (op == OP_ADD) {
        r0 = a0 + b0;
      } else if (op == OP_SUB) {
        r0 = a0 - b0;
      } else if (op == OP_MUL) {
        r0 = a0 * b0;
      } else if (op == OP_DIV) {
        r0 = b0 != 0 ? a0 / b0 : 0;
      } else if (op == OP_SHL) {
        r0 = a0 << (b0 & 63);
      } else if (op == OP_SHR) {
        r0 = a0 >> (b0 & 63);
      } else if (op == OP_BAND) {
        r0 = a0 & b0;
      } else if (op == OP_BOR) {
        r0 = a0 | b0;
      } else if (op == OP_BXOR) {
        r0 = a0 ^ b0;
      } else if (op == OP_SEXT8) {
        r0 = <i64>(<i8>a0);
      } else if (op == OP_SEXT16) {
        r0 = <i64>(<i16>a0);
      } else if (op == OP_CMP_EQ) {
        r0 = a0 == b0 ? 1 : 0;
      } else if (op == OP_CMP_LT) {
        r0 = a0 < b0 ? 1 : 0;
      } else if (op == OP_STRUCT_INIT) {
        r0 = a0;
        r1 = b0;
      } else if (op == OP_STRUCT_FIELD) {
        r0 = imm0 == 0 ? a0 : a1;
      } else if (op == OP_TYPE_INFO) {
        r0 = queryTypeInfo(<i32>imm0, imm1);
      } else if (op == OP_SELECT) {
        const c0: i64 = extra >= 0 ? load<i64>(evalVal0Ptr + (<usize>extra << 3)) : 0;
        const c1: i64 = extra >= 0 ? load<i64>(evalVal1Ptr + (<usize>extra << 3)) : 0;
        if (a0 != 0) {
          r0 = b0;
          r1 = b1;
        } else {
          r0 = c0;
          r1 = c1;
        }
      } else if (op == OP_PHI) {
        if (prevBlk == getBlkPred0(curBlk)) {
          r0 = a0;
          r1 = a1;
        } else {
          r0 = b0;
          r1 = b1;
        }
      } else if (op == OP_JMP) {
        nextBlk = <i32>imm0;
        break;
      } else if (op == OP_COND_BR) {
        nextBlk = a0 != 0 ? <i32>imm0 : imm1;
        break;
      } else if (op == OP_RET) {
        return a0 ^ (a1 * 31);
      }

      store<i64>(evalVal0Ptr + (<usize>id << 3), r0);
      store<i64>(evalVal1Ptr + (<usize>id << 3), r1);
    }

    prevBlk = curBlk;
    curBlk = nextBlk;
  }

  return 0;
}
