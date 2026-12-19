// Abstract-interpretation lattice & Zig comptime constant-folding engine.
// Uses Wasm 2.0 v128 multi-lane status tuples (value, known_flag/tag) and
// reference-types indirect dispatch table (StaticArray<FoldHandler>).

import {
  MAX_BLOCKS,
  MAX_INSTS,
  OP_ADD,
  OP_ARG,
  OP_BAND,
  OP_BOR,
  OP_BXOR,
  OP_CMP_EQ,
  OP_CMP_LT,
  OP_COND_BR,
  OP_CONST_BOOL,
  OP_CONST_INT,
  OP_DIV,
  OP_JMP,
  OP_MUL,
  OP_NOP,
  OP_PHI,
  OP_RET,
  OP_SELECT,
  OP_SEXT16,
  OP_SEXT8,
  OP_SHL,
  OP_SHR,
  OP_STRUCT_FIELD,
  OP_STRUCT_INIT,
  OP_SUB,
  OP_TYPE_INFO,
  getBlkCount,
  getBlkInst,
  getBlkPred0,
  getBlkPred1,
  getInstBlk,
  getInstExtra,
  getInstImm0,
  getInstImm1,
  getInstLhs,
  getInstOp,
  getInstRhs,
  isBlkAlive,
  numBlocks,
  numInsts,
  queryTypeInfo,
  setBlkAlive,
  setInstImm0,
  setInstLhs,
  setInstOp,
  setInstRhs,
} from "./ir";

// Lattice knowledge states:
export const LAT_UNDEF: i32 = 0;
export const LAT_KNOWN: i32 = 1;        // Scalar comptime value known
export const LAT_KNOWN_STRUCT: i32 = 2; // 2-field comptime struct known
export const LAT_DYNAMIC: i32 = 3;      // Runtime-only value

// Lattice storage in static memory.data
const latTagPtr: usize = memory.data(MAX_INSTS * 4);
const latVal0Ptr: usize = memory.data(MAX_INSTS * 8);
const latVal1Ptr: usize = memory.data(MAX_INSTS * 8);

// Pack (value, known_flag_and_tag) into a 128-bit v128 multi-lane tuple
@inline
function packLatticeTuple(val: i64, knownFlag: i32, tag: i32): v128 {
  const status: i64 = (<i64>tag << 32) | (<i64>knownFlag & 0xffffffff);
  return i64x2(val, status);
}

@inline
function tupleValue(t: v128): i64 {
  return i64x2.extract_lane(t, 0);
}

@inline
function tupleKnownFlag(t: v128): i32 {
  return <i32>(i64x2.extract_lane(t, 1) & 0xffffffff);
}

@inline
function tupleTag(t: v128): i32 {
  return <i32>(i64x2.extract_lane(t, 1) >>> 32);
}

@inline function getLatTag(id: i32): i32 { return load<i32>(latTagPtr + (<usize>id << 2)); }
@inline function getLatVal0(id: i32): i64 { return load<i64>(latVal0Ptr + (<usize>id << 3)); }
@inline function getLatVal1(id: i32): i64 { return load<i64>(latVal1Ptr + (<usize>id << 3)); }

@inline
function setLat(id: i32, tag: i32, v0: i64, v1: i64): void {
  store<i32>(latTagPtr + (<usize>id << 2), tag);
  store<i64>(latVal0Ptr + (<usize>id << 3), v0);
  store<i64>(latVal1Ptr + (<usize>id << 3), v1);
}

// Reference-types indirect dispatch table for binary arithmetic comptime folders
type BinFoldFn = (a: i64, b: i64, aKnown: bool, bKnown: bool) => v128;

const binFolders: StaticArray<BinFoldFn> = [
  // 0: ADD
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(a + b, 1, LAT_KNOWN);
    if (ak && a == 0) return packLatticeTuple(0, 2, LAT_DYNAMIC); // algebraic pass lhs==0 -> rhs
    if (bk && b == 0) return packLatticeTuple(0, 3, LAT_DYNAMIC); // algebraic pass rhs==0 -> lhs
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
  // 1: SUB
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(a - b, 1, LAT_KNOWN);
    if (bk && b == 0) return packLatticeTuple(0, 3, LAT_DYNAMIC);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
  // 2: MUL
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(a * b, 1, LAT_KNOWN);
    if ((ak && a == 0) || (bk && b == 0)) return packLatticeTuple(0, 1, LAT_KNOWN);
    if (ak && a == 1) return packLatticeTuple(0, 2, LAT_DYNAMIC);
    if (bk && b == 1) return packLatticeTuple(0, 3, LAT_DYNAMIC);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
  // 3: DIV
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(b != 0 ? a / b : 0, 1, LAT_KNOWN);
    if (ak && a == 0) return packLatticeTuple(0, 1, LAT_KNOWN);
    if (bk && b == 1) return packLatticeTuple(0, 3, LAT_DYNAMIC);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
  // 4: SHL
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(a << (b & 63), 1, LAT_KNOWN);
    if (bk && (b & 63) == 0) return packLatticeTuple(0, 3, LAT_DYNAMIC);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
  // 5: SHR
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(a >> (b & 63), 1, LAT_KNOWN);
    if (bk && (b & 63) == 0) return packLatticeTuple(0, 3, LAT_DYNAMIC);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
  // 6: BAND
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(a & b, 1, LAT_KNOWN);
    if ((ak && a == 0) || (bk && b == 0)) return packLatticeTuple(0, 1, LAT_KNOWN);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
  // 7: BOR
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(a | b, 1, LAT_KNOWN);
    if (ak && a == 0) return packLatticeTuple(0, 2, LAT_DYNAMIC);
    if (bk && b == 0) return packLatticeTuple(0, 3, LAT_DYNAMIC);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
  // 8: BXOR
  (a: i64, b: i64, ak: bool, bk: bool): v128 => {
    if (ak && bk) return packLatticeTuple(a ^ b, 1, LAT_KNOWN);
    if (ak && a == 0) return packLatticeTuple(0, 2, LAT_DYNAMIC);
    if (bk && b == 0) return packLatticeTuple(0, 3, LAT_DYNAMIC);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  },
];

export let foldedConstants: i32 = 0;
export let foldedBranches: i32 = 0;
export let deadBlocksPruned: i32 = 0;

export function resetOptStats(): void {
  foldedConstants = 0;
  foldedBranches = 0;
  deadBlocksPruned = 0;
}

function joinPhiValues(p0Alive: bool, p1Alive: bool, lTag: i32, l0: i64, l1: i64, rTag: i32, r0: i64, r1: i64): v128 {
  if (p0Alive && !p1Alive) {
    return packLatticeTuple(l0, lTag == LAT_KNOWN ? 1 : 0, lTag);
  }
  if (!p0Alive && p1Alive) {
    return packLatticeTuple(r0, rTag == LAT_KNOWN ? 1 : 0, rTag);
  }
  if (lTag == LAT_UNDEF) {
    return packLatticeTuple(r0, rTag == LAT_KNOWN ? 1 : 0, rTag);
  }
  if (rTag == LAT_UNDEF) {
    return packLatticeTuple(l0, lTag == LAT_KNOWN ? 1 : 0, lTag);
  }
  if (lTag == LAT_KNOWN && rTag == LAT_KNOWN && l0 == r0) {
    return packLatticeTuple(l0, 1, LAT_KNOWN);
  }
  if (lTag == LAT_KNOWN_STRUCT && rTag == LAT_KNOWN_STRUCT && l0 == r0 && l1 == r1) {
    return packLatticeTuple(l0, 1, LAT_KNOWN_STRUCT);
  }
  return packLatticeTuple(0, 0, LAT_DYNAMIC);
}

// Evaluates one instruction in the abstract lattice, returning packed (value, known_flag/tag).
function evalAbstractInst(id: i32): v128 {
  const op = getInstOp(id);
  const lhs = getInstLhs(id);
  const rhs = getInstRhs(id);
  const extra = getInstExtra(id);
  const imm0 = getInstImm0(id);
  const imm1 = getInstImm1(id);

  if (op == OP_CONST_INT || op == OP_CONST_BOOL) {
    setLat(id, LAT_KNOWN, imm0, 0);
    return packLatticeTuple(imm0, 1, LAT_KNOWN);
  }
  if (op == OP_ARG) {
    setLat(id, LAT_DYNAMIC, 0, 0);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  }
  if (op == OP_TYPE_INFO) {
    const info = queryTypeInfo(<i32>imm0, imm1);
    setLat(id, LAT_KNOWN, info, 0);
    return packLatticeTuple(info, 1, LAT_KNOWN);
  }

  const lTag = lhs >= 0 ? getLatTag(lhs) : LAT_UNDEF;
  const rTag = rhs >= 0 ? getLatTag(rhs) : LAT_UNDEF;
  const l0 = lhs >= 0 ? getLatVal0(lhs) : 0;
  const l1 = lhs >= 0 ? getLatVal1(lhs) : 0;
  const r0 = rhs >= 0 ? getLatVal0(rhs) : 0;
  const r1 = rhs >= 0 ? getLatVal1(rhs) : 0;

  if (op >= OP_ADD && op <= OP_BXOR) {
    if (lhs == rhs && op == OP_BXOR && lhs >= 0) {
      setLat(id, LAT_KNOWN, 0, 0);
      return packLatticeTuple(0, 1, LAT_KNOWN);
    }
    const fn = unchecked(binFolders[op - OP_ADD]);
    const res = fn(l0, r0, lTag == LAT_KNOWN, rTag == LAT_KNOWN);
    const kflag = tupleKnownFlag(res);
    const val = tupleValue(res);
    if (kflag == 1) {
      setLat(id, LAT_KNOWN, val, 0);
    } else if (kflag == 2 && rhs >= 0) {
      setLat(id, rTag, r0, r1);
      return packLatticeTuple(r0, rTag == LAT_KNOWN ? 1 : 0, rTag);
    } else if (kflag == 3 && lhs >= 0) {
      setLat(id, lTag, l0, l1);
      return packLatticeTuple(l0, lTag == LAT_KNOWN ? 1 : 0, lTag);
    } else {
      setLat(id, LAT_DYNAMIC, 0, 0);
    }
    return res;
  }

  if (op == OP_SEXT8) {
    if (lTag == LAT_KNOWN) {
      const sv: i64 = <i64>(<i8>l0);
      setLat(id, LAT_KNOWN, sv, 0);
      return packLatticeTuple(sv, 1, LAT_KNOWN);
    }
    setLat(id, LAT_DYNAMIC, 0, 0);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  }
  if (op == OP_SEXT16) {
    if (lTag == LAT_KNOWN) {
      const sv: i64 = <i64>(<i16>l0);
      setLat(id, LAT_KNOWN, sv, 0);
      return packLatticeTuple(sv, 1, LAT_KNOWN);
    }
    setLat(id, LAT_DYNAMIC, 0, 0);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  }
  if (op == OP_CMP_EQ) {
    if (lTag == LAT_KNOWN && rTag == LAT_KNOWN) {
      const v: i64 = l0 == r0 ? 1 : 0;
      setLat(id, LAT_KNOWN, v, 0);
      return packLatticeTuple(v, 1, LAT_KNOWN);
    }
    if (lhs == rhs && lhs >= 0) {
      setLat(id, LAT_KNOWN, 1, 0);
      return packLatticeTuple(1, 1, LAT_KNOWN);
    }
    setLat(id, LAT_DYNAMIC, 0, 0);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  }
  if (op == OP_CMP_LT) {
    if (lTag == LAT_KNOWN && rTag == LAT_KNOWN) {
      const v: i64 = l0 < r0 ? 1 : 0;
      setLat(id, LAT_KNOWN, v, 0);
      return packLatticeTuple(v, 1, LAT_KNOWN);
    }
    setLat(id, LAT_DYNAMIC, 0, 0);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  }
  if (op == OP_STRUCT_INIT) {
    if (lTag == LAT_KNOWN && rTag == LAT_KNOWN) {
      setLat(id, LAT_KNOWN_STRUCT, l0, r0);
      return packLatticeTuple(l0, 1, LAT_KNOWN_STRUCT);
    }
    setLat(id, LAT_DYNAMIC, 0, 0);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  }
  if (op == OP_STRUCT_FIELD) {
    if (lTag == LAT_KNOWN_STRUCT) {
      const fv: i64 = imm0 == 0 ? l0 : l1;
      setLat(id, LAT_KNOWN, fv, 0);
      return packLatticeTuple(fv, 1, LAT_KNOWN);
    }
    setLat(id, LAT_DYNAMIC, 0, 0);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  }
  if (op == OP_SELECT) {
    if (lTag == LAT_KNOWN) {
      const chosen = l0 != 0 ? rhs : extra;
      const cTag = getLatTag(chosen);
      const c0 = getLatVal0(chosen);
      const c1 = getLatVal1(chosen);
      setLat(id, cTag, c0, c1);
      return packLatticeTuple(c0, cTag == LAT_KNOWN ? 1 : 0, cTag);
    }
    setLat(id, LAT_DYNAMIC, 0, 0);
    return packLatticeTuple(0, 0, LAT_DYNAMIC);
  }
  if (op == OP_PHI) {
    const curBlk = getInstBlk(id);
    const p0 = getBlkPred0(curBlk);
    const p1 = getBlkPred1(curBlk);
    const p0Alive = p0 >= 0 ? isBlkAlive(p0) : false;
    const p1Alive = p1 >= 0 ? isBlkAlive(p1) : false;
    const joined = joinPhiValues(p0Alive, p1Alive, lTag, l0, l1, rTag, r0, r1);
    const jTag = tupleTag(joined);
    if (jTag == LAT_KNOWN_STRUCT) {
      const v1 = (p0Alive && lTag == LAT_KNOWN_STRUCT) ? l1 : r1;
      setLat(id, LAT_KNOWN_STRUCT, tupleValue(joined), v1);
    } else {
      setLat(id, jTag, tupleValue(joined), 0);
    }
    return joined;
  }

  return packLatticeTuple(0, 0, LAT_DYNAMIC);
}

export function runComptimeFold(): u64 {
  for (let i: i32 = 0; i < numInsts; i++) {
    setLat(i, LAT_UNDEF, 0, 0);
  }
  // Only block 0 starts reachable; propagate reachability through alive edges
  setBlkAlive(0, true);
  for (let b: i32 = 1; b < numBlocks; b++) {
    setBlkAlive(b, false);
  }

  let accHash: u64 = 0xcbf29ce484222325;

  // Fixed-point abstract interpretation + reachability iteration
  for (let iter: i32 = 0; iter < 6; iter++) {
    let changed = false;
    for (let b: i32 = 0; b < numBlocks; b++) {
      if (!isBlkAlive(b)) continue;
      const cnt = getBlkCount(b);
      for (let k: i32 = 0; k < cnt; k++) {
        const id = getBlkInst(b, k);
        const op = getInstOp(id);
        if (op == OP_NOP || op == OP_RET) continue;

        if (op == OP_JMP) {
          const tgt = <i32>getInstImm0(id);
          if (!isBlkAlive(tgt)) {
            setBlkAlive(tgt, true);
            changed = true;
          }
          continue;
        }
        if (op == OP_COND_BR) {
          const condId = getInstLhs(id);
          const cTag = getLatTag(condId);
          const tBlk = <i32>getInstImm0(id);
          const fBlk = getInstImm1(id);
          if (cTag == LAT_KNOWN) {
            const taken = getLatVal0(condId) != 0 ? tBlk : fBlk;
            if (!isBlkAlive(taken)) {
              setBlkAlive(taken, true);
              changed = true;
            }
          } else if (cTag == LAT_DYNAMIC) {
            if (!isBlkAlive(tBlk)) { setBlkAlive(tBlk, true); changed = true; }
            if (!isBlkAlive(fBlk)) { setBlkAlive(fBlk, true); changed = true; }
          }
          continue;
        }

        const prevTag = getLatTag(id);
        const prev0 = getLatVal0(id);
        const res = evalAbstractInst(id);
        const newTag = tupleTag(res);
        const new0 = tupleValue(res);
        if (newTag != prevTag || new0 != prev0) {
          changed = true;
        }
        accHash = (accHash ^ <u64>tupleKnownFlag(res) ^ (<u64>new0)) * 1099511628211;
      }
    }
    if (!changed) break;
  }

  // Rewrite folded constants & fold constant branches into OP_JMP
  for (let b: i32 = 0; b < numBlocks; b++) {
    if (!isBlkAlive(b)) {
      deadBlocksPruned++;
      continue;
    }
    const cnt = getBlkCount(b);
    for (let k: i32 = 0; k < cnt; k++) {
      const id = getBlkInst(b, k);
      const op = getInstOp(id);
      if (op == OP_COND_BR) {
        const condId = getInstLhs(id);
        if (getLatTag(condId) == LAT_KNOWN) {
          const taken = getLatVal0(condId) != 0 ? <i32>getInstImm0(id) : getInstImm1(id);
          setInstOp(id, OP_JMP);
          setInstImm0(id, <i64>taken);
          setInstLhs(id, -1);
          foldedBranches++;
        }
      } else if (
        op != OP_CONST_INT &&
        op != OP_CONST_BOOL &&
        op != OP_ARG &&
        op != OP_JMP &&
        op != OP_RET &&
        op != OP_NOP &&
        op != OP_STRUCT_INIT
      ) {
        if (getLatTag(id) == LAT_KNOWN) {
          setInstOp(id, OP_CONST_INT);
          setInstImm0(id, getLatVal0(id));
          setInstLhs(id, -1);
          setInstRhs(id, -1);
          foldedConstants++;
        }
      }
    }
  }

  return accHash;
}
