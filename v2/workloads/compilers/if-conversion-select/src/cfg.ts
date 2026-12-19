// Static-arena 3-address SSA CFG representation & deterministic interpreter.

export const MAX_BLOCKS: i32 = 64;
export const MAX_INSTS: i32 = 256;
export const MAX_VALS: i32 = 256;
export const MAX_BLK_INSTS: i32 = 32;
export const MAX_PREDS: i32 = 8;

// Instruction opcodes
export const OP_NOP: i32 = 0;
export const OP_CONST: i32 = 1;
export const OP_ARG: i32 = 2;
export const OP_ADD: i32 = 3;
export const OP_SUB: i32 = 4;
export const OP_MUL: i32 = 5;
export const OP_AND: i32 = 6;
export const OP_OR: i32 = 7;
export const OP_XOR: i32 = 8;
export const OP_SHL: i32 = 9;
export const OP_SHR: i32 = 10;
export const OP_SLT: i32 = 11;
export const OP_SEQ: i32 = 12;
export const OP_DIV: i32 = 13;    // Potentially trapping (unsafe to speculate)
export const OP_LOAD: i32 = 14;   // Memory read / potential trap
export const OP_STORE: i32 = 15;  // Side effect (unsafe to speculate)
export const OP_SELECT: i32 = 16; // Branchless select: op0 ? op1 : op2
export const OP_PHI: i32 = 17;    // 2-input phi: (op0 from imm0, op1 from imm1)
export const OP_BR: i32 = 18;     // Unconditional branch to target0
export const OP_BRCOND: i32 = 19; // Conditional branch: op0 ? target0 : target1
export const OP_RET: i32 = 20;    // Return op0

// Instruction storage (SoA in static memory.data)
const instOpPtr: usize = memory.data(MAX_INSTS * 4);
const instDstPtr: usize = memory.data(MAX_INSTS * 4);
const instOp0Ptr: usize = memory.data(MAX_INSTS * 4);
const instOp1Ptr: usize = memory.data(MAX_INSTS * 4);
const instOp2Ptr: usize = memory.data(MAX_INSTS * 4);
const instImm0Ptr: usize = memory.data(MAX_INSTS * 4);
const instImm1Ptr: usize = memory.data(MAX_INSTS * 4);
const instBlkPtr: usize = memory.data(MAX_INSTS * 4);

// Block storage
const blkAlivePtr: usize = memory.data(MAX_BLOCKS);
const blkInstCntPtr: usize = memory.data(MAX_BLOCKS * 4);
const blkInstsPtr: usize = memory.data(MAX_BLOCKS * MAX_BLK_INSTS * 4);
const blkSucc0Ptr: usize = memory.data(MAX_BLOCKS * 4);
const blkSucc1Ptr: usize = memory.data(MAX_BLOCKS * 4);
const blkProbPtr: usize = memory.data(MAX_BLOCKS * 4); // Taken probability in [0..1000] permille
const blkPredCntPtr: usize = memory.data(MAX_BLOCKS * 4);
const blkPredsPtr: usize = memory.data(MAX_BLOCKS * MAX_PREDS * 4);

// Interpreter scratch buffers
const valBufPtr: usize = memory.data(MAX_VALS * 4);
const simMemPtr: usize = memory.data(64 * 4);

export let numBlocks: i32 = 0;
export let numInsts: i32 = 0;
export let numVals: i32 = 0;

@inline export function getInstOp(i: i32): i32 { return load<i32>(instOpPtr + (<usize>i << 2)); }
@inline export function setInstOp(i: i32, v: i32): void { store<i32>(instOpPtr + (<usize>i << 2), v); }
@inline export function getInstDst(i: i32): i32 { return load<i32>(instDstPtr + (<usize>i << 2)); }
@inline export function setInstDst(i: i32, v: i32): void { store<i32>(instDstPtr + (<usize>i << 2), v); }
@inline export function getInstOp0(i: i32): i32 { return load<i32>(instOp0Ptr + (<usize>i << 2)); }
@inline export function setInstOp0(i: i32, v: i32): void { store<i32>(instOp0Ptr + (<usize>i << 2), v); }
@inline export function getInstOp1(i: i32): i32 { return load<i32>(instOp1Ptr + (<usize>i << 2)); }
@inline export function setInstOp1(i: i32, v: i32): void { store<i32>(instOp1Ptr + (<usize>i << 2), v); }
@inline export function getInstOp2(i: i32): i32 { return load<i32>(instOp2Ptr + (<usize>i << 2)); }
@inline export function setInstOp2(i: i32, v: i32): void { store<i32>(instOp2Ptr + (<usize>i << 2), v); }
@inline export function getInstImm0(i: i32): i32 { return load<i32>(instImm0Ptr + (<usize>i << 2)); }
@inline export function setInstImm0(i: i32, v: i32): void { store<i32>(instImm0Ptr + (<usize>i << 2), v); }
@inline export function getInstImm1(i: i32): i32 { return load<i32>(instImm1Ptr + (<usize>i << 2)); }
@inline export function setInstImm1(i: i32, v: i32): void { store<i32>(instImm1Ptr + (<usize>i << 2), v); }
@inline export function getInstBlk(i: i32): i32 { return load<i32>(instBlkPtr + (<usize>i << 2)); }
@inline export function setInstBlk(i: i32, v: i32): void { store<i32>(instBlkPtr + (<usize>i << 2), v); }

@inline export function isBlkAlive(b: i32): bool { return load<u8>(blkAlivePtr + <usize>b) != 0; }
@inline export function setBlkAlive(b: i32, a: bool): void { store<u8>(blkAlivePtr + <usize>b, a ? 1 : 0); }
@inline export function getBlkInstCnt(b: i32): i32 { return load<i32>(blkInstCntPtr + (<usize>b << 2)); }
@inline export function setBlkInstCnt(b: i32, c: i32): void { store<i32>(blkInstCntPtr + (<usize>b << 2), c); }
@inline export function getBlkInst(b: i32, idx: i32): i32 {
  return load<i32>(blkInstsPtr + ((<usize>b * <usize>MAX_BLK_INSTS + <usize>idx) << 2));
}
@inline export function setBlkInst(b: i32, idx: i32, inst: i32): void {
  store<i32>(blkInstsPtr + ((<usize>b * <usize>MAX_BLK_INSTS + <usize>idx) << 2), inst);
}
@inline export function getBlkSucc0(b: i32): i32 { return load<i32>(blkSucc0Ptr + (<usize>b << 2)); }
@inline export function setBlkSucc0(b: i32, s: i32): void { store<i32>(blkSucc0Ptr + (<usize>b << 2), s); }
@inline export function getBlkSucc1(b: i32): i32 { return load<i32>(blkSucc1Ptr + (<usize>b << 2)); }
@inline export function setBlkSucc1(b: i32, s: i32): void { store<i32>(blkSucc1Ptr + (<usize>b << 2), s); }
@inline export function getBlkProb(b: i32): i32 { return load<i32>(blkProbPtr + (<usize>b << 2)); }
@inline export function setBlkProb(b: i32, p: i32): void { store<i32>(blkProbPtr + (<usize>b << 2), p); }
@inline export function getBlkPredCnt(b: i32): i32 { return load<i32>(blkPredCntPtr + (<usize>b << 2)); }
@inline export function getBlkPred(b: i32, idx: i32): i32 {
  return load<i32>(blkPredsPtr + ((<usize>b * <usize>MAX_PREDS + <usize>idx) << 2));
}

export function resetIR(): void {
  numBlocks = 0;
  numInsts = 0;
  numVals = 0;
  // Bulk-memory zeroing (Wasm 2.0)
  memory.fill(blkAlivePtr, 0, MAX_BLOCKS);
  memory.fill(blkInstCntPtr, 0, MAX_BLOCKS * 4);
  memory.fill(blkPredCntPtr, 0, MAX_BLOCKS * 4);
}

export function newVal(): i32 {
  const v: i32 = numVals++;
  return v;
}

export function newBlock(): i32 {
  const b: i32 = numBlocks++;
  setBlkAlive(b, true);
  setBlkInstCnt(b, 0);
  setBlkSucc0(b, -1);
  setBlkSucc1(b, -1);
  setBlkProb(b, 500);
  return b;
}

export function emitInst(
  blk: i32,
  op: i32,
  dst: i32,
  op0: i32,
  op1: i32,
  op2: i32,
  imm0: i32,
  imm1: i32
): i32 {
  const id: i32 = numInsts++;
  setInstOp(id, op);
  setInstDst(id, dst);
  setInstOp0(id, op0);
  setInstOp1(id, op1);
  setInstOp2(id, op2);
  setInstImm0(id, imm0);
  setInstImm1(id, imm1);
  setInstBlk(id, blk);
  const cnt: i32 = getBlkInstCnt(blk);
  setBlkInst(blk, cnt, id);
  setBlkInstCnt(blk, cnt + 1);
  if (op == OP_BR) {
    setBlkSucc0(blk, imm0);
    setBlkSucc1(blk, -1);
  } else if (op == OP_BRCOND) {
    setBlkSucc0(blk, imm0);
    setBlkSucc1(blk, imm1);
  }
  return id;
}

export function rebuildPredecessors(): void {
  memory.fill(blkPredCntPtr, 0, <usize>numBlocks << 2);
  for (let b: i32 = 0; b < numBlocks; b++) {
    if (!isBlkAlive(b)) continue;
    const s0: i32 = getBlkSucc0(b);
    const s1: i32 = getBlkSucc1(b);
    if (s0 >= 0 && isBlkAlive(s0)) {
      const c: i32 = getBlkPredCnt(s0);
      if (c < MAX_PREDS) {
        store<i32>(blkPredsPtr + ((<usize>s0 * <usize>MAX_PREDS + <usize>c) << 2), b);
        store<i32>(blkPredCntPtr + (<usize>s0 << 2), c + 1);
      }
    }
    if (s1 >= 0 && s1 != s0 && isBlkAlive(s1)) {
      const c: i32 = getBlkPredCnt(s1);
      if (c < MAX_PREDS) {
        store<i32>(blkPredsPtr + ((<usize>s1 * <usize>MAX_PREDS + <usize>c) << 2), b);
        store<i32>(blkPredCntPtr + (<usize>s1 << 2), c + 1);
      }
    }
  }
}

export function isSpeculationSafe(op: i32): bool {
  return op != OP_DIV && op != OP_LOAD && op != OP_STORE;
}

// Evaluates the CFG deterministically from entry block 0.
export function evalCFG(a0: i32, a1: i32, a2: i32, a3: i32): i64 {
  memory.fill(valBufPtr, 0, <usize>numVals << 2);
  for (let i: i32 = 0; i < 64; i++) {
    store<i32>(simMemPtr + (<usize>i << 2), (i * 17 + a0) ^ 0x5a5a);
  }

  let cur: i32 = 0;
  let prev: i32 = -1;
  let steps: i32 = 0;
  let memDigest: u32 = 0;

  while (cur >= 0 && steps < 512) {
    steps++;
    const cnt: i32 = getBlkInstCnt(cur);
    let nextBlk: i32 = -1;

    for (let idx: i32 = 0; idx < cnt; idx++) {
      const id: i32 = getBlkInst(cur, idx);
      const op: i32 = getInstOp(id);
      const dst: i32 = getInstDst(id);
      const o0: i32 = getInstOp0(id);
      const o1: i32 = getInstOp1(id);
      const o2: i32 = getInstOp2(id);
      const imm0: i32 = getInstImm0(id);
      const imm1: i32 = getInstImm1(id);

      const v0: i32 = o0 >= 0 ? load<i32>(valBufPtr + (<usize>o0 << 2)) : 0;
      const v1: i32 = o1 >= 0 ? load<i32>(valBufPtr + (<usize>o1 << 2)) : 0;
      const v2: i32 = o2 >= 0 ? load<i32>(valBufPtr + (<usize>o2 << 2)) : 0;

      if (op == OP_NOP) {
        continue;
      } else if (op == OP_CONST) {
        store<i32>(valBufPtr + (<usize>dst << 2), imm0);
      } else if (op == OP_ARG) {
        let av: i32 = a0;
        if (imm0 == 1) av = a1;
        else if (imm0 == 2) av = a2;
        else if (imm0 == 3) av = a3;
        store<i32>(valBufPtr + (<usize>dst << 2), av);
      } else if (op == OP_ADD) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 + v1);
      } else if (op == OP_SUB) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 - v1);
      } else if (op == OP_MUL) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 * v1);
      } else if (op == OP_AND) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 & v1);
      } else if (op == OP_OR) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 | v1);
      } else if (op == OP_XOR) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 ^ v1);
      } else if (op == OP_SHL) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 << (v1 & 31));
      } else if (op == OP_SHR) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 >> (v1 & 31));
      } else if (op == OP_SLT) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 < v1 ? 1 : 0);
      } else if (op == OP_SEQ) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 == v1 ? 1 : 0);
      } else if (op == OP_DIV) {
        if (v1 == 0) return -0x7FFFFFFF;
        store<i32>(valBufPtr + (<usize>dst << 2), v0 / v1);
      } else if (op == OP_LOAD) {
        const addr: i32 = v0 & 63;
        store<i32>(valBufPtr + (<usize>dst << 2), load<i32>(simMemPtr + (<usize>addr << 2)));
      } else if (op == OP_STORE) {
        const addr: i32 = v0 & 63;
        store<i32>(simMemPtr + (<usize>addr << 2), v1);
        memDigest = (memDigest * 16777619) ^ <u32>v1 ^ (<u32>addr << 8);
      } else if (op == OP_SELECT) {
        store<i32>(valBufPtr + (<usize>dst << 2), v0 != 0 ? v1 : v2);
      } else if (op == OP_PHI) {
        const chosen: i32 = prev == imm0 ? v0 : v1;
        store<i32>(valBufPtr + (<usize>dst << 2), chosen);
      } else if (op == OP_BR) {
        nextBlk = imm0;
        break;
      } else if (op == OP_BRCOND) {
        nextBlk = v0 != 0 ? imm0 : imm1;
        break;
      } else if (op == OP_RET) {
        return (<i64>v0) ^ (<i64>memDigest << 32);
      }
    }
    prev = cur;
    cur = nextBlk;
  }
  return -0x7FFFFFFE;
}
