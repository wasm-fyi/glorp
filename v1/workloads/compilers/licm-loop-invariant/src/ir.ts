export const MAX_BLOCKS: i32 = 256;
export const MAX_INSTS: i32 = 2048;
export const MAX_EDGES: i32 = 8;
export const MAX_PHI_ARGS: i32 = 6;
export const MAX_BLK_INSTS: i32 = 64;

export const OP_NOP: i32 = 0;
export const OP_CONST: i32 = 1;
export const OP_ADD: i32 = 2;
export const OP_SUB: i32 = 3;
export const OP_MUL: i32 = 4;
export const OP_XOR: i32 = 5;
export const OP_SHL: i32 = 6;
export const OP_CMP_LT: i32 = 7;
export const OP_DIV: i32 = 8;
export const OP_LOAD: i32 = 9;
export const OP_STORE: i32 = 10;
export const OP_PHI: i32 = 11;
export const OP_BR_COND: i32 = 12;
export const OP_JMP: i32 = 13;
export const OP_RET: i32 = 14;

// Block layout (bytes):
// pred_cnt(4), succ_cnt(4), inst_cnt(4), term_inst(4), preds[8](32), succs[8](32), insts[64](256) = 336 bytes
const BLK_STRIDE: i32 = 336;
const BLK_PTR: usize = memory.data(MAX_BLOCKS * BLK_STRIDE);

// Inst layout (bytes):
// op(4), block(4), dst(4), lhs(4), rhs(4), imm(4), phi_cnt(4), flags(4), phi_vals[6](24), phi_blks[6](24) = 80 bytes
const INST_STRIDE: i32 = 80;
const INST_PTR: usize = memory.data(MAX_INSTS * INST_STRIDE);

// Value -> defining inst index
const DEF_INST_PTR: usize = memory.data(MAX_INSTS * 4);

export let numBlocks: i32 = 0;
export let numInsts: i32 = 0;
export let numVals: i32 = 0;

export function resetProgram(): void {
  numBlocks = 0;
  numInsts = 0;
  numVals = 0;
  for (let i: i32 = 0; i < MAX_INSTS; i++) {
    store<i32>(DEF_INST_PTR + <usize>(i << 2), -1);
  }
}

@inline function blkBase(b: i32): usize {
  return BLK_PTR + <usize>(b * BLK_STRIDE);
}

@inline function instBase(i: i32): usize {
  return INST_PTR + <usize>(i * INST_STRIDE);
}

export function addBlock(): i32 {
  if (numBlocks >= MAX_BLOCKS) return -1;
  const id: i32 = numBlocks;
  numBlocks++;
  const p: usize = blkBase(id);
  store<i32>(p + 0, 0);   // pred_cnt
  store<i32>(p + 4, 0);   // succ_cnt
  store<i32>(p + 8, 0);   // inst_cnt
  store<i32>(p + 12, -1); // term_inst
  return id;
}

export function getPredCnt(b: i32): i32 { return load<i32>(blkBase(b) + 0); }
export function getSuccCnt(b: i32): i32 { return load<i32>(blkBase(b) + 4); }
export function getBlkInstCnt(b: i32): i32 { return load<i32>(blkBase(b) + 8); }
export function getTermInst(b: i32): i32 { return load<i32>(blkBase(b) + 12); }
export function setPredCnt(b: i32, v: i32): void { store<i32>(blkBase(b) + 0, v); }
export function setSuccCnt(b: i32, v: i32): void { store<i32>(blkBase(b) + 4, v); }
export function setBlkInstCnt(b: i32, v: i32): void { store<i32>(blkBase(b) + 8, v); }
export function setTermInst(b: i32, v: i32): void { store<i32>(blkBase(b) + 12, v); }

export function getPred(b: i32, idx: i32): i32 { return load<i32>(blkBase(b) + 16 + <usize>(idx << 2)); }
export function setPred(b: i32, idx: i32, v: i32): void { store<i32>(blkBase(b) + 16 + <usize>(idx << 2), v); }
export function getSucc(b: i32, idx: i32): i32 { return load<i32>(blkBase(b) + 48 + <usize>(idx << 2)); }
export function setSucc(b: i32, idx: i32, v: i32): void { store<i32>(blkBase(b) + 48 + <usize>(idx << 2), v); }
export function getBlkInst(b: i32, idx: i32): i32 { return load<i32>(blkBase(b) + 80 + <usize>(idx << 2)); }
export function setBlkInst(b: i32, idx: i32, v: i32): void { store<i32>(blkBase(b) + 80 + <usize>(idx << 2), v); }

export function addEdge(from: i32, to: i32): void {
  const sc: i32 = getSuccCnt(from);
  for (let i: i32 = 0; i < sc; i++) {
    if (getSucc(from, i) == to) return;
  }
  const pc: i32 = getPredCnt(to);
  if (sc < MAX_EDGES && pc < MAX_EDGES) {
    setSucc(from, sc, to);
    setSuccCnt(from, sc + 1);
    setPred(to, pc, from);
    setPredCnt(to, pc + 1);
  }
}

export function redirectEdge(from: i32, oldTo: i32, newTo: i32): void {
  const sc: i32 = getSuccCnt(from);
  for (let i: i32 = 0; i < sc; i++) {
    if (getSucc(from, i) == oldTo) {
      setSucc(from, i, newTo);
      break;
    }
  }
  // Remove `from` from oldTo preds
  const opc: i32 = getPredCnt(oldTo);
  for (let i: i32 = 0; i < opc; i++) {
    if (getPred(oldTo, i) == from) {
      for (let j: i32 = i; j < opc - 1; j++) {
        setPred(oldTo, j, getPred(oldTo, j + 1));
      }
      setPredCnt(oldTo, opc - 1);
      break;
    }
  }
  // Add `from` to newTo preds
  const npc: i32 = getPredCnt(newTo);
  let found: bool = false;
  for (let i: i32 = 0; i < npc; i++) {
    if (getPred(newTo, i) == from) { found = true; break; }
  }
  if (!found && npc < MAX_EDGES) {
    setPred(newTo, npc, from);
    setPredCnt(newTo, npc + 1);
  }
}

export function getOp(i: i32): i32 { return load<i32>(instBase(i) + 0); }
export function getInstBlk(i: i32): i32 { return load<i32>(instBase(i) + 4); }
export function getDst(i: i32): i32 { return load<i32>(instBase(i) + 8); }
export function getLhs(i: i32): i32 { return load<i32>(instBase(i) + 12); }
export function getRhs(i: i32): i32 { return load<i32>(instBase(i) + 16); }
export function getImm(i: i32): i32 { return load<i32>(instBase(i) + 20); }
export function getPhiCnt(i: i32): i32 { return load<i32>(instBase(i) + 24); }
export function getFlags(i: i32): i32 { return load<i32>(instBase(i) + 28); }

export function setInstBlk(i: i32, v: i32): void { store<i32>(instBase(i) + 4, v); }
export function setImm(i: i32, v: i32): void { store<i32>(instBase(i) + 20, v); }
export function setPhiCnt(i: i32, v: i32): void { store<i32>(instBase(i) + 24, v); }
export function setFlags(i: i32, v: i32): void { store<i32>(instBase(i) + 28, v); }

export function getPhiVal(i: i32, k: i32): i32 { return load<i32>(instBase(i) + 32 + <usize>(k << 2)); }
export function setPhiVal(i: i32, k: i32, v: i32): void { store<i32>(instBase(i) + 32 + <usize>(k << 2), v); }
export function getPhiBlk(i: i32, k: i32): i32 { return load<i32>(instBase(i) + 56 + <usize>(k << 2)); }
export function setPhiBlk(i: i32, k: i32, v: i32): void { store<i32>(instBase(i) + 56 + <usize>(k << 2), v); }

export function getDefInst(val: i32): i32 {
  if (val < 0 || val >= numVals) return -1;
  return load<i32>(DEF_INST_PTR + <usize>(val << 2));
}

export function emitInst(blk: i32, op: i32, lhs: i32, rhs: i32, imm: i32, hasDst: bool): i32 {
  if (numInsts >= MAX_INSTS) return -1;
  const idx: i32 = numInsts;
  numInsts++;
  const p: usize = instBase(idx);
  let dst: i32 = -1;
  if (hasDst && numVals < MAX_INSTS) {
    dst = numVals;
    store<i32>(DEF_INST_PTR + <usize>(dst << 2), idx);
    numVals++;
  }
  store<i32>(p + 0, op);
  store<i32>(p + 4, blk);
  store<i32>(p + 8, dst);
  store<i32>(p + 12, lhs);
  store<i32>(p + 16, rhs);
  store<i32>(p + 20, imm);
  store<i32>(p + 24, 0);
  store<i32>(p + 28, 0);

  const cnt: i32 = getBlkInstCnt(blk);
  if (cnt < MAX_BLK_INSTS) {
    setBlkInst(blk, cnt, idx);
    setBlkInstCnt(blk, cnt + 1);
  }
  if (op == OP_BR_COND || op == OP_JMP || op == OP_RET) {
    setTermInst(blk, idx);
  }
  return idx;
}

export function addPhiArg(instIdx: i32, val: i32, blk: i32): void {
  const k: i32 = getPhiCnt(instIdx);
  if (k < MAX_PHI_ARGS) {
    setPhiVal(instIdx, k, val);
    setPhiBlk(instIdx, k, blk);
    setPhiCnt(instIdx, k + 1);
  }
}

export function insertBeforeTerm(blk: i32, instIdx: i32): void {
  const cnt: i32 = getBlkInstCnt(blk);
  if (cnt >= MAX_BLK_INSTS) return;
  const termPos: i32 = cnt - 1;
  if (termPos >= 0) {
    const term: i32 = getBlkInst(blk, termPos);
    setBlkInst(blk, termPos, instIdx);
    setBlkInst(blk, cnt, term);
  } else {
    setBlkInst(blk, cnt, instIdx);
  }
  setBlkInstCnt(blk, cnt + 1);
  setInstBlk(instIdx, blk);
}

export function removeInstFromBlock(blk: i32, instIdx: i32): void {
  const cnt: i32 = getBlkInstCnt(blk);
  for (let i: i32 = 0; i < cnt; i++) {
    if (getBlkInst(blk, i) == instIdx) {
      for (let j: i32 = i; j < cnt - 1; j++) {
        setBlkInst(blk, j, getBlkInst(blk, j + 1));
      }
      setBlkInstCnt(blk, cnt - 1);
      return;
    }
  }
}
