import {
  ORD_DAY,
  ORD_QTY,
  PROD_FEATURES,
  QUERY_WEIGHTS,
  QUERY_PERMS,
  tableRowCount,
  tableReadCol,
  indexBuf,
  indexCount,
  indexSeekGe,
  ephemeralReset,
  ephemeralInsert,
  ephemeralExists,
  sorterReset,
  sorterInsert,
  sorterSort,
  sorterCount,
  sorterLoadField,
  hashAggReset,
  hashAggStep,
  hashAggNextValid,
  hashAggKey,
  hashAggCnt,
  hashAggSum1,
  hashAggSum2,
  hashAggMin,
  hashAggMax,
} from "./storage";
import * as T from "./types";
import { simdFilterOrders4, simdScoreFeature16 } from "./simd_ops";

// ============================================================================
// Static VDBE VM State (Register File, Cursor Array, Program Tape, Telemetry)
// ============================================================================

const REG_TAG = memory.data(T.NUM_REGS);
const REG_I64 = memory.data(T.NUM_REGS * 8);
const REG_F64 = memory.data(T.NUM_REGS * 8);

// Cursor Array (16 cursors: kind(u8), targetId(i32), pos(i32), limit(i32))
const CUR_KIND = memory.data(T.NUM_CURSORS);
const CUR_TARGET = memory.data(T.NUM_CURSORS * 4);
const CUR_POS = memory.data(T.NUM_CURSORS * 4);
const CUR_LIMIT = memory.data(T.NUM_CURSORS * 4);

// Bytecode Program Buffer (512 instructions * 24 bytes)
const PROG_BUF = memory.data(T.MAX_OPS * <i32>T.OP_STRIDE);

export let progLen: i32 = 0;
export let vmHalted: bool = false;
export let vmInstructionsExecuted: u64 = 0;
export let vmResultRows: u64 = 0;
export let vmResultHash: u64 = 0xcbf29ce484222325;

// Opcode handler function type for indirect dispatch table
type OpcodeHandler = (pc: i32) => i32;

@inline
function mixHash(v: u64): void {
  vmResultHash = (vmResultHash ^ v) * 0x100000001b3;
}

// Program instruction accessors
@inline function opCode(pc: i32): u8 { return load<u8>(PROG_BUF + (<usize>pc * T.OP_STRIDE)); }
@inline function opP5(pc: i32): u16 { return load<u16>(PROG_BUF + (<usize>pc * T.OP_STRIDE) + 2); }
@inline function opP1(pc: i32): i32 { return load<i32>(PROG_BUF + (<usize>pc * T.OP_STRIDE) + 4); }
@inline function opP2(pc: i32): i32 { return load<i32>(PROG_BUF + (<usize>pc * T.OP_STRIDE) + 8); }
@inline function opP3(pc: i32): i32 { return load<i32>(PROG_BUF + (<usize>pc * T.OP_STRIDE) + 12); }
@inline function opP4(pc: i32): i64 { return load<i64>(PROG_BUF + (<usize>pc * T.OP_STRIDE) + 16); }

// Register helpers
@inline function setRegInt(r: i32, v: i64): void {
  store<u8>(REG_TAG + <usize>r, T.MEM_INT);
  store<i64>(REG_I64 + (<usize>r << 3), v);
}
@inline function setRegReal(r: i32, v: f64): void {
  store<u8>(REG_TAG + <usize>r, T.MEM_REAL);
  store<f64>(REG_F64 + (<usize>r << 3), v);
}
@inline function setRegNull(r: i32): void {
  store<u8>(REG_TAG + <usize>r, T.MEM_NULL);
  store<i64>(REG_I64 + (<usize>r << 3), 0);
}
@inline function getRegInt(r: i32): i64 { return load<i64>(REG_I64 + (<usize>r << 3)); }
@inline function getRegReal(r: i32): f64 {
  if (load<u8>(REG_TAG + <usize>r) == T.MEM_REAL) {
    return load<f64>(REG_F64 + (<usize>r << 3));
  }
  return <f64>load<i64>(REG_I64 + (<usize>r << 3));
}

export function vmResetAll(): void {
  vmInstructionsExecuted = 0;
  vmResultRows = 0;
  vmResultHash = 0xcbf29ce484222325;
  vmResetProgram();
}

export function vmResetProgram(): void {
  progLen = 0;
  vmHalted = false;
  memory.fill(REG_TAG, 0, T.NUM_REGS);
  memory.fill(REG_I64, 0, T.NUM_REGS * 8);
  memory.fill(REG_F64, 0, T.NUM_REGS * 8);
  memory.fill(CUR_KIND, 0, T.NUM_CURSORS);
}

export function emitOp(opcode: u8, p1: i32 = 0, p2: i32 = 0, p3: i32 = 0, p4: i64 = 0, p5: u16 = 0): i32 {
  const addr = progLen++;
  const base = PROG_BUF + (<usize>addr * T.OP_STRIDE);
  store<u8>(base, opcode);
  store<u8>(base + 1, 0);
  store<u16>(base + 2, p5);
  store<i32>(base + 4, p1);
  store<i32>(base + 8, p2);
  store<i32>(base + 12, p3);
  store<i64>(base + 16, p4);
  return addr;
}

export function patchP2(addr: i32, targetPc: i32): void {
  store<i32>(PROG_BUF + (<usize>addr * T.OP_STRIDE) + 8, targetPc);
}

// ============================================================================
// VDBE Opcode Handler Table (53 handlers dispatched via indirect call table)
// ============================================================================

function hNop(pc: i32): i32 { return pc + 1; }
function hInit(pc: i32): i32 { return opP2(pc); }
function hHalt(_pc: i32): i32 { vmHalted = true; return -1; }
function hGoto(pc: i32): i32 { return opP2(pc); }
function hIf(pc: i32): i32 { return getRegInt(opP1(pc)) != 0 ? opP2(pc) : pc + 1; }
function hIfNot(pc: i32): i32 { return getRegInt(opP1(pc)) == 0 ? opP2(pc) : pc + 1; }
function hGosub(pc: i32): i32 { setRegInt(opP1(pc), <i64>(pc + 1)); return opP2(pc); }
function hReturn(pc: i32): i32 { return <i32>getRegInt(opP1(pc)); }

function hNull(pc: i32): i32 { setRegNull(opP1(pc)); return pc + 1; }
function hInteger(pc: i32): i32 { setRegInt(opP1(pc), opP4(pc)); return pc + 1; }
function hReal(pc: i32): i32 { setRegReal(opP1(pc), reinterpret<f64>(opP4(pc))); return pc + 1; }
function hCopy(pc: i32): i32 {
  const s = opP1(pc);
  const d = opP2(pc);
  store<u8>(REG_TAG + <usize>d, load<u8>(REG_TAG + <usize>s));
  store<i64>(REG_I64 + (<usize>d << 3), load<i64>(REG_I64 + (<usize>s << 3)));
  store<f64>(REG_F64 + (<usize>d << 3), load<f64>(REG_F64 + (<usize>s << 3)));
  return pc + 1;
}

function hAdd(pc: i32): i32 { setRegInt(opP3(pc), getRegInt(opP1(pc)) + getRegInt(opP2(pc))); return pc + 1; }
function hSub(pc: i32): i32 { setRegInt(opP3(pc), getRegInt(opP1(pc)) - getRegInt(opP2(pc))); return pc + 1; }
function hMul(pc: i32): i32 { setRegInt(opP3(pc), getRegInt(opP1(pc)) * getRegInt(opP2(pc))); return pc + 1; }
function hDiv(pc: i32): i32 {
  const b = getRegInt(opP2(pc));
  setRegInt(opP3(pc), b != 0 ? getRegInt(opP1(pc)) / b : 0);
  return pc + 1;
}
function hRem(pc: i32): i32 {
  const b = getRegInt(opP2(pc));
  setRegInt(opP3(pc), b != 0 ? getRegInt(opP1(pc)) % b : 0);
  return pc + 1;
}
function hAddImm(pc: i32): i32 {
  const r = opP1(pc);
  setRegInt(r, getRegInt(r) + opP4(pc));
  return pc + 1;
}

function hEq(pc: i32): i32 { return getRegInt(opP1(pc)) == getRegInt(opP3(pc)) ? opP2(pc) : pc + 1; }
function hNe(pc: i32): i32 { return getRegInt(opP1(pc)) != getRegInt(opP3(pc)) ? opP2(pc) : pc + 1; }
function hLt(pc: i32): i32 { return getRegInt(opP1(pc)) < getRegInt(opP3(pc)) ? opP2(pc) : pc + 1; }
function hLe(pc: i32): i32 { return getRegInt(opP1(pc)) <= getRegInt(opP3(pc)) ? opP2(pc) : pc + 1; }
function hGt(pc: i32): i32 { return getRegInt(opP1(pc)) > getRegInt(opP3(pc)) ? opP2(pc) : pc + 1; }
function hGe(pc: i32): i32 { return getRegInt(opP1(pc)) >= getRegInt(opP3(pc)) ? opP2(pc) : pc + 1; }

function hOpenRead(pc: i32): i32 {
  const c = opP1(pc);
  const tbl = opP2(pc);
  store<u8>(CUR_KIND + <usize>c, T.CUR_TABLE);
  store<i32>(CUR_TARGET + (<usize>c << 2), tbl);
  store<i32>(CUR_POS + (<usize>c << 2), 0);
  store<i32>(CUR_LIMIT + (<usize>c << 2), tableRowCount(tbl));
  return pc + 1;
}

function hOpenIndex(pc: i32): i32 {
  const c = opP1(pc);
  const idx = opP2(pc);
  store<u8>(CUR_KIND + <usize>c, T.CUR_INDEX);
  store<i32>(CUR_TARGET + (<usize>c << 2), idx);
  store<i32>(CUR_POS + (<usize>c << 2), 0);
  store<i32>(CUR_LIMIT + (<usize>c << 2), indexCount(idx));
  return pc + 1;
}

function hOpenEphemeral(pc: i32): i32 {
  const c = opP1(pc);
  store<u8>(CUR_KIND + <usize>c, T.CUR_EPHEMERAL);
  ephemeralReset();
  return pc + 1;
}

function hClose(pc: i32): i32 {
  store<u8>(CUR_KIND + <usize>opP1(pc), T.CUR_CLOSED);
  return pc + 1;
}

function hRewind(pc: i32): i32 {
  const c = opP1(pc);
  const lim = load<i32>(CUR_LIMIT + (<usize>c << 2));
  store<i32>(CUR_POS + (<usize>c << 2), 0);
  return lim <= 0 ? opP2(pc) : pc + 1;
}

function hLast(pc: i32): i32 {
  const c = opP1(pc);
  const kind = load<u8>(CUR_KIND + <usize>c);
  const lim = kind == T.CUR_SORTER ? sorterCount : load<i32>(CUR_LIMIT + (<usize>c << 2));
  if (lim <= 0) return opP2(pc);
  store<i32>(CUR_POS + (<usize>c << 2), lim - 1);
  return pc + 1;
}

function hNext(pc: i32): i32 {
  const c = opP1(pc);
  const p = load<i32>(CUR_POS + (<usize>c << 2)) + 1;
  const lim = load<i32>(CUR_LIMIT + (<usize>c << 2));
  store<i32>(CUR_POS + (<usize>c << 2), p);
  return p < lim ? opP2(pc) : pc + 1;
}

function hPrev(pc: i32): i32 {
  const c = opP1(pc);
  const p = load<i32>(CUR_POS + (<usize>c << 2)) - 1;
  store<i32>(CUR_POS + (<usize>c << 2), p);
  return p >= 0 ? opP2(pc) : pc + 1;
}

function hSeekGe(pc: i32): i32 {
  const c = opP1(pc);
  const idx = load<i32>(CUR_TARGET + (<usize>c << 2));
  const target = <i32>getRegInt(opP3(pc));
  const pos = indexSeekGe(idx, target);
  const lim = load<i32>(CUR_LIMIT + (<usize>c << 2));
  store<i32>(CUR_POS + (<usize>c << 2), pos);
  return pos >= lim ? opP2(pc) : pc + 1;
}

function hIdxKey(pc: i32): i32 {
  const c = opP1(pc);
  const idx = load<i32>(CUR_TARGET + (<usize>c << 2));
  const pos = load<i32>(CUR_POS + (<usize>c << 2));
  const k = load<i32>(indexBuf(idx) + (<usize>pos << 3));
  setRegInt(opP2(pc), <i64>k);
  return pc + 1;
}

function hIdxRowid(pc: i32): i32 {
  const c = opP1(pc);
  const idx = load<i32>(CUR_TARGET + (<usize>c << 2));
  const pos = load<i32>(CUR_POS + (<usize>c << 2));
  const rid = load<i32>(indexBuf(idx) + (<usize>pos << 3) + 4);
  setRegInt(opP2(pc), <i64>rid);
  return pc + 1;
}

function hSeekRowid(pc: i32): i32 {
  const c = opP1(pc);
  const rid = <i32>getRegInt(opP3(pc));
  const lim = load<i32>(CUR_LIMIT + (<usize>c << 2));
  if (rid < 0 || rid >= lim) return opP2(pc);
  store<i32>(CUR_POS + (<usize>c << 2), rid);
  return pc + 1;
}

function hColumn(pc: i32): i32 {
  const c = opP1(pc);
  const col = opP2(pc);
  const tbl = load<i32>(CUR_TARGET + (<usize>c << 2));
  const pos = load<i32>(CUR_POS + (<usize>c << 2));
  setRegInt(opP3(pc), tableReadCol(tbl, pos, col));
  return pc + 1;
}

function hRowid(pc: i32): i32 {
  const c = opP1(pc);
  setRegInt(opP2(pc), <i64>load<i32>(CUR_POS + (<usize>c << 2)));
  return pc + 1;
}

function hInsertEph(pc: i32): i32 {
  ephemeralInsert(getRegInt(opP2(pc)), getRegInt(opP3(pc)));
  return pc + 1;
}

function hEphExists(pc: i32): i32 {
  return ephemeralExists(getRegInt(opP3(pc))) ? pc + 1 : opP2(pc);
}

function hSorterOpen(pc: i32): i32 {
  const c = opP1(pc);
  store<u8>(CUR_KIND + <usize>c, T.CUR_SORTER);
  sorterReset(opP2(pc));
  return pc + 1;
}

function hSorterInsert(pc: i32): i32 {
  const baseR = opP2(pc);
  sorterInsert(
    getRegInt(baseR),
    getRegInt(baseR + 1),
    getRegInt(baseR + 2),
    getRegInt(baseR + 3)
  );
  return pc + 1;
}

function hSorterSort(pc: i32): i32 {
  const c = opP1(pc);
  sorterSort();
  store<i32>(CUR_POS + (<usize>c << 2), 0);
  store<i32>(CUR_LIMIT + (<usize>c << 2), sorterCount);
  return sorterCount <= 0 ? opP2(pc) : pc + 1;
}

function hSorterData(pc: i32): i32 {
  const c = opP1(pc);
  const baseR = opP2(pc);
  const pos = load<i32>(CUR_POS + (<usize>c << 2));
  setRegInt(baseR, sorterLoadField(pos, 0));
  setRegInt(baseR + 1, sorterLoadField(pos, 1));
  setRegInt(baseR + 2, sorterLoadField(pos, 2));
  setRegInt(baseR + 3, sorterLoadField(pos, 3));
  return pc + 1;
}

function hSorterNext(pc: i32): i32 {
  const c = opP1(pc);
  const p = load<i32>(CUR_POS + (<usize>c << 2)) + 1;
  store<i32>(CUR_POS + (<usize>c << 2), p);
  return p < sorterCount ? opP2(pc) : pc + 1;
}

function hHashAggOpen(pc: i32): i32 {
  const c = opP1(pc);
  store<u8>(CUR_KIND + <usize>c, T.CUR_HASH_AGG);
  hashAggReset();
  return pc + 1;
}

function hHashAggStep(pc: i32): i32 {
  const baseR = opP2(pc);
  hashAggStep(
    getRegInt(baseR),
    getRegInt(baseR + 1),
    getRegInt(baseR + 2),
    getRegReal(baseR + 3)
  );
  return pc + 1;
}

function hHashAggRewind(pc: i32): i32 {
  const c = opP1(pc);
  const first = hashAggNextValid(0);
  store<i32>(CUR_POS + (<usize>c << 2), first);
  return first < 0 ? opP2(pc) : pc + 1;
}

function hHashAggData(pc: i32): i32 {
  const c = opP1(pc);
  const baseR = opP2(pc);
  const slot = load<i32>(CUR_POS + (<usize>c << 2));
  setRegInt(baseR, hashAggKey(slot));
  setRegInt(baseR + 1, hashAggCnt(slot));
  setRegInt(baseR + 2, hashAggSum1(slot));
  setRegInt(baseR + 3, hashAggSum2(slot));
  setRegInt(baseR + 4, <i64>hashAggMin(slot));
  setRegInt(baseR + 5, <i64>hashAggMax(slot));
  return pc + 1;
}

function hHashAggNext(pc: i32): i32 {
  const c = opP1(pc);
  const cur = load<i32>(CUR_POS + (<usize>c << 2));
  const nxt = hashAggNextValid(cur + 1);
  store<i32>(CUR_POS + (<usize>c << 2), nxt);
  return nxt >= 0 ? opP2(pc) : pc + 1;
}

// Wasm 3.0 Relaxed-SIMD Vectorized Batch Filter on 4 consecutive ORDERS rows
function hSimdBatchFilter(pc: i32): i32 {
  const c = opP1(pc);
  const loDay = opP2(pc);
  const hiDay = opP3(pc);
  const dstReg = <i32>opP4(pc);
  const minQty = <i32>opP5(pc);
  const pos = load<i32>(CUR_POS + (<usize>c << 2));
  const mask = simdFilterOrders4(
    ORD_DAY + (<usize>pos << 2),
    ORD_QTY + (<usize>pos << 2),
    loDay,
    hiDay,
    minQty
  );
  setRegInt(dstReg, <i64>mask);
  return pc + 1;
}

// Wasm 3.0 Relaxed-SIMD Product Feature Dot-Product Scorer
function hSimdScoreProd(pc: i32): i32 {
  const prodId = <i32>getRegInt(opP1(pc));
  const profile = opP2(pc) & 3;
  const dstReg = opP3(pc);
  const bias = <i32>opP4(pc);
  const score = simdScoreFeature16(
    PROD_FEATURES + (<usize>(prodId & 255) << 4),
    QUERY_WEIGHTS + (<usize>profile << 4),
    QUERY_PERMS + (<usize>profile << 4),
    bias
  );
  setRegInt(dstReg, <i64>score);
  return pc + 1;
}

function hResultRow(pc: i32): i32 {
  const baseR = opP1(pc);
  const count = opP2(pc);
  vmResultRows++;
  for (let i: i32 = 0; i < count; i++) {
    const r = baseR + i;
    const tag = load<u8>(REG_TAG + <usize>r);
    if (tag == T.MEM_REAL) {
      mixHash(reinterpret<u64>(load<f64>(REG_F64 + (<usize>r << 3))));
    } else {
      mixHash(<u64>load<i64>(REG_I64 + (<usize>r << 3)));
    }
  }
  return pc + 1;
}

// Immutable module-level indirect opcode dispatch table (allocated once at instantiation)
const OPCODE_TABLE: StaticArray<OpcodeHandler> = [
  hNop,
  hInit,
  hHalt,
  hGoto,
  hIf,
  hIfNot,
  hGosub,
  hReturn,
  hNull,
  hInteger,
  hReal,
  hCopy,
  hAdd,
  hSub,
  hMul,
  hDiv,
  hRem,
  hAddImm,
  hEq,
  hNe,
  hLt,
  hLe,
  hGt,
  hGe,
  hOpenRead,
  hOpenIndex,
  hOpenEphemeral,
  hClose,
  hRewind,
  hLast,
  hNext,
  hPrev,
  hSeekGe,
  hIdxKey,
  hIdxRowid,
  hSeekRowid,
  hColumn,
  hRowid,
  hInsertEph,
  hEphExists,
  hSorterOpen,
  hSorterInsert,
  hSorterSort,
  hSorterData,
  hSorterNext,
  hHashAggOpen,
  hHashAggStep,
  hHashAggRewind,
  hHashAggData,
  hHashAggNext,
  hSimdBatchFilter,
  hSimdScoreProd,
  hResultRow,
];

/**
 * Executes the loaded VDBE bytecode program through the indirect opcode table.
 */
export function vmExecute(): void {
  let pc: i32 = 0;
  vmHalted = false;
  while (!vmHalted && pc >= 0 && pc < progLen) {
    const op = <i32>opCode(pc);
    vmInstructionsExecuted++;
    const handler = unchecked(OPCODE_TABLE[op < T.NUM_OPCODES ? op : 0]);
    pc = handler(pc);
  }
}
