import {
  BrilOp,
  MAX_ARGS,
  MAX_VARS,
  blkEnd,
  blkStart,
  blkSucc0,
  blkSucc1,
  fnArgCount,
  fnArgVars,
  fnBlkCount,
  fnBlkStart,
  gNumFuncs,
  getInstrArg,
  getPhiInBlk,
  instrArg0,
  instrArg1,
  instrArgCount,
  instrDead,
  instrDest,
  instrLbl0,
  instrLbl1,
  instrOp,
  instrVal,
} from "./bril_ir";
import { getBlkPhiCount, getBlkPhiInstr } from "./ssa_opt";

// Wasm 2.0 binary module emitter lowering Bril SSA CFGs with multi-value block/func types & funcref table

export const WASM_BUF_CAP: i32 = 8192;
export const wasmBuf = new StaticArray<u8>(WASM_BUF_CAP);
export let wasmLen: i32 = 0;

const secBuf = new StaticArray<u8>(4096);
let secLen: i32 = 0;

const bodyBuf = new StaticArray<u8>(2048);
let bodyLen: i32 = 0;

// Map SSA var ID -> Wasm local index
const varToLocal = new StaticArray<i16>(MAX_VARS);

@inline
function emitByte(b: u8): void {
  if (wasmLen < WASM_BUF_CAP) {
    unchecked((wasmBuf[wasmLen] = b));
    wasmLen++;
  }
}

@inline
function secByte(b: u8): void {
  if (secLen < 4096) {
    unchecked((secBuf[secLen] = b));
    secLen++;
  }
}

@inline
function bodyByte(b: u8): void {
  if (bodyLen < 2048) {
    unchecked((bodyBuf[bodyLen] = b));
    bodyLen++;
  }
}

function writeUlebSec(v: u32): void {
  let val = v;
  while (true) {
    let b = <u8>(val & 0x7F);
    val >>>= 7;
    if (val != 0) b |= 0x80;
    secByte(b);
    if (val == 0) break;
  }
}

function writeUlebBody(v: u32): void {
  let val = v;
  while (true) {
    let b = <u8>(val & 0x7F);
    val >>>= 7;
    if (val != 0) b |= 0x80;
    bodyByte(b);
    if (val == 0) break;
  }
}

function writeSlebBody(v: i64): void {
  let val = v;
  let more = true;
  while (more) {
    let b = <u8>(val & 0x7F);
    val >>= 7;
    const signBit = (b & 0x40) != 0;
    if ((val == 0 && !signBit) || (val == -1 && signBit)) {
      more = false;
    } else {
      b |= 0x80;
    }
    bodyByte(b);
  }
}

function flushSection(secId: u8): void {
  emitByte(secId);
  // Write section length as ULEB128
  let val = <u32>secLen;
  while (true) {
    let b = <u8>(val & 0x7F);
    val >>>= 7;
    if (val != 0) b |= 0x80;
    emitByte(b);
    if (val == 0) break;
  }
  for (let i: i32 = 0; i < secLen; i++) {
    emitByte(unchecked(secBuf[i]));
  }
  secLen = 0;
}

const phiMoveDstLocs = new StaticArray<i16>(64);

function emitPhiMovesForEdge(fromBlk: i32, toBlk: i32): void {
  if (toBlk < 0) return;
  const pc = getBlkPhiCount(toBlk);
  let pushed: i32 = 0;
  for (let p: i32 = 0; p < pc; p++) {
    const pi = getBlkPhiInstr(toBlk, p);
    if (unchecked(instrDead[pi]) != 0) continue;
    const dst = <i32>unchecked(instrDest[pi]);
    if (dst < 0) continue;
    const ac = <i32>unchecked(instrArgCount[pi]);
    for (let k: i32 = 0; k < ac; k++) {
      if (<i32>getPhiInBlk(pi, k) == fromBlk) {
        const av = <i32>getInstrArg(pi, k);
        if (av >= 0) {
          const srcLoc = <i32>unchecked(varToLocal[av]);
          const dstLoc = <i32>unchecked(varToLocal[dst]);
          if (srcLoc >= 0 && dstLoc >= 0 && srcLoc != dstLoc && pushed < 64) {
            bodyByte(0x20); // local.get
            writeUlebBody(<u32>srcLoc);
            unchecked((phiMoveDstLocs[pushed] = <i16>dstLoc));
            pushed++;
          }
        }
        break;
      }
    }
  }
  // Pop in reverse order for exact parallel Phi assignment
  for (let idx = pushed - 1; idx >= 0; idx--) {
    bodyByte(0x21); // local.set
    writeUlebBody(<u32>unchecked(phiMoveDstLocs[idx]));
  }
}

function emitFunctionBody(fnIdx: i32): void {
  bodyLen = 0;
  for (let i: i32 = 0; i < MAX_VARS; i++) unchecked((varToLocal[i] = -1));

  // Assign locals: args first, then local dispatch state PC local, then SSA vars
  let localCount: i32 = 0;
  const argc = <i32>unchecked(fnArgCount[fnIdx]);
  for (let k: i32 = 0; k < argc; k++) {
    const av = <i32>unchecked(fnArgVars[fnIdx * MAX_ARGS + k]);
    unchecked((varToLocal[av] = <i16>localCount));
    localCount++;
  }

  // Dedicated state variable local (__pc : i32) and return scratch (__ret : i64)
  const pcLocal = localCount++;
  const retLocal = localCount++;

  const bStart = <i32>unchecked(fnBlkStart[fnIdx]);
  const bCount = <i32>unchecked(fnBlkCount[fnIdx]);
  const bEnd = bStart + bCount;

  // Map all Phi dests and instruction dests to i64 locals
  let i64LocalCount: i32 = 1; // retLocal
  for (let b = bStart; b < bEnd; b++) {
    const pc = getBlkPhiCount(b);
    for (let p: i32 = 0; p < pc; p++) {
      const pi = getBlkPhiInstr(b, p);
      if (unchecked(instrDead[pi]) != 0) continue;
      const dst = <i32>unchecked(instrDest[pi]);
      if (dst >= 0 && unchecked(varToLocal[dst]) < 0) {
        unchecked((varToLocal[dst] = <i16>localCount));
        localCount++;
        i64LocalCount++;
      }
    }
    const s = <i32>unchecked(blkStart[b]);
    const e = <i32>unchecked(blkEnd[b]);
    for (let i = s; i < e; i++) {
      if (unchecked(instrDead[i]) != 0) continue;
      const dst = <i32>unchecked(instrDest[i]);
      if (dst >= 0 && unchecked(varToLocal[dst]) < 0) {
        unchecked((varToLocal[dst] = <i16>localCount));
        localCount++;
        i64LocalCount++;
      }
    }
  }

  // Local declarations: 2 compressed groups (1 i32 for __pc, i64LocalCount i64s)
  writeUlebBody(2);
  writeUlebBody(1);
  bodyByte(0x7F); // i32
  writeUlebBody(<u32>i64LocalCount);
  bodyByte(0x7E); // i64

  // Initialize __pc = 0
  bodyByte(0x41); // i32.const 0
  writeSlebBody(0);
  bodyByte(0x21); // local.set __pc
  writeUlebBody(<u32>pcLocal);

  // Outer dispatch loop + multi-value block returning (i64, i32) status pair
  // Block type = type index 1 ( () -> (i64, i32) )
  bodyByte(0x02); // block (result i64 i32) -> multi-value block type!
  writeSlebBody(1); // type 1
  bodyByte(0x03); // loop (void)
  bodyByte(0x40);

  for (let b = bStart; b < bEnd; b++) {
    const relB = b - bStart;
    // if (__pc == relB)
    bodyByte(0x20); // local.get __pc
    writeUlebBody(<u32>pcLocal);
    bodyByte(0x41); // i32.const relB
    writeSlebBody(<i64>relB);
    bodyByte(0x46); // i32.eq
    bodyByte(0x04); // if
    bodyByte(0x40);

    const s = <i32>unchecked(blkStart[b]);
    const e = <i32>unchecked(blkEnd[b]);
    let emittedTerm = false;

    for (let i = s; i < e; i++) {
      if (unchecked(instrDead[i]) != 0) continue;
      const op = <BrilOp>unchecked(instrOp[i]);
      if (op == BrilOp.Phi || op == BrilOp.Nop) continue;

      const dst = <i32>unchecked(instrDest[i]);
      const dstLoc = dst >= 0 ? <i32>unchecked(varToLocal[dst]) : -1;
      const a0 = <i32>unchecked(instrArg0[i]);
      const a1 = <i32>unchecked(instrArg1[i]);
      const loc0 = a0 >= 0 ? <i32>unchecked(varToLocal[a0]) : -1;
      const loc1 = a1 >= 0 ? <i32>unchecked(varToLocal[a1]) : -1;

      if (op == BrilOp.Const && dstLoc >= 0) {
        bodyByte(0x42); // i64.const
        writeSlebBody(unchecked(instrVal[i]));
        bodyByte(0x21);
        writeUlebBody(<u32>dstLoc);
      } else if (op == BrilOp.Id && dstLoc >= 0 && loc0 >= 0) {
        bodyByte(0x20);
        writeUlebBody(<u32>loc0);
        bodyByte(0x21);
        writeUlebBody(<u32>dstLoc);
      } else if (
        (op == BrilOp.Add ||
          op == BrilOp.Sub ||
          op == BrilOp.Mul ||
          op == BrilOp.Div ||
          op == BrilOp.Eq ||
          op == BrilOp.Lt ||
          op == BrilOp.Gt ||
          op == BrilOp.Le ||
          op == BrilOp.Ge ||
          op == BrilOp.And ||
          op == BrilOp.Or) &&
        dstLoc >= 0 &&
        loc0 >= 0 &&
        loc1 >= 0
      ) {
        bodyByte(0x20);
        writeUlebBody(<u32>loc0);
        bodyByte(0x20);
        writeUlebBody(<u32>loc1);
        if (op == BrilOp.Add) bodyByte(0x7C); // i64.add
        else if (op == BrilOp.Sub) bodyByte(0x7D); // i64.sub
        else if (op == BrilOp.Mul) bodyByte(0x7E); // i64.mul
        else if (op == BrilOp.Div) bodyByte(0x7F); // i64.div_s
        else if (op == BrilOp.Eq) {
          bodyByte(0x51); // i64.eq -> i32
          bodyByte(0xAD); // i64.extend_i32_u
        } else if (op == BrilOp.Lt) {
          bodyByte(0x53); // i64.lt_s
          bodyByte(0xAD);
        } else if (op == BrilOp.Gt) {
          bodyByte(0x55); // i64.gt_s
          bodyByte(0xAD);
        } else if (op == BrilOp.Le) {
          bodyByte(0x57); // i64.le_s
          bodyByte(0xAD);
        } else if (op == BrilOp.Ge) {
          bodyByte(0x59); // i64.ge_s
          bodyByte(0xAD);
        } else if (op == BrilOp.And) {
          bodyByte(0x83); // i64.and
        } else if (op == BrilOp.Or) {
          bodyByte(0x84); // i64.or
        }
        bodyByte(0x21);
        writeUlebBody(<u32>dstLoc);
      } else if (op == BrilOp.Not && dstLoc >= 0 && loc0 >= 0) {
        bodyByte(0x20);
        writeUlebBody(<u32>loc0);
        bodyByte(0x50); // i64.eqz -> i32
        bodyByte(0xAD); // i64.extend_i32_u
        bodyByte(0x21);
        writeUlebBody(<u32>dstLoc);
      } else if (op == BrilOp.Jmp) {
        const target = <i32>unchecked(instrLbl0[i]);
        emitPhiMovesForEdge(b, target);
        bodyByte(0x41);
        writeSlebBody(<i64>(target >= bStart ? target - bStart : 0));
        bodyByte(0x21);
        writeUlebBody(<u32>pcLocal);
        bodyByte(0x0C); // br 1 (loop)
        writeUlebBody(1);
        emittedTerm = true;
      } else if (op == BrilOp.Br && loc0 >= 0) {
        const tTrue = <i32>unchecked(instrLbl0[i]);
        const tFalse = <i32>unchecked(instrLbl1[i]);
        bodyByte(0x20);
        writeUlebBody(<u32>loc0);
        bodyByte(0x50); // i64.eqz
        bodyByte(0x45); // i32.eqz (true if != 0)
        bodyByte(0x04); // if
        bodyByte(0x40);
        emitPhiMovesForEdge(b, tTrue);
        bodyByte(0x41);
        writeSlebBody(<i64>(tTrue >= bStart ? tTrue - bStart : 0));
        bodyByte(0x21);
        writeUlebBody(<u32>pcLocal);
        bodyByte(0x05); // else
        emitPhiMovesForEdge(b, tFalse);
        bodyByte(0x41);
        writeSlebBody(<i64>(tFalse >= bStart ? tFalse - bStart : 0));
        bodyByte(0x21);
        writeUlebBody(<u32>pcLocal);
        bodyByte(0x0B); // end if
        bodyByte(0x0C); // br 1 (loop)
        writeUlebBody(1);
        emittedTerm = true;
      } else if (op == BrilOp.Ret) {
        if (loc0 >= 0) {
          bodyByte(0x20);
          writeUlebBody(<u32>loc0);
        } else {
          bodyByte(0x42);
          writeSlebBody(0);
        }
        bodyByte(0x41); // status = 1 (returned)
        writeSlebBody(1);
        bodyByte(0x0C); // br 2 (exit multi-value block with (i64, i32))
        writeUlebBody(2);
        emittedTerm = true;
      }
    }

    if (!emittedTerm) {
      const nextB = <i32>unchecked(blkSucc0[b]);
      if (nextB >= bStart && nextB < bEnd) {
        emitPhiMovesForEdge(b, nextB);
        bodyByte(0x41);
        writeSlebBody(<i64>(nextB - bStart));
        bodyByte(0x21);
        writeUlebBody(<u32>pcLocal);
        bodyByte(0x0C); // br 1 (loop)
        writeUlebBody(1);
      } else {
        bodyByte(0x42);
        writeSlebBody(0);
        bodyByte(0x41);
        writeSlebBody(0);
        bodyByte(0x0C); // br 2 (exit multi-value block)
        writeUlebBody(2);
      }
    }

    bodyByte(0x0B); // end if (__pc == relB)
  }

  // Fallback exit of loop
  bodyByte(0x42);
  writeSlebBody(0);
  bodyByte(0x41);
  writeSlebBody(0);
  bodyByte(0x0B); // end loop (unreachable fallback? Actually loop has void type so br 1 above jumps, fallback leaves block)
  bodyByte(0x0B); // end block (result i64 i32)

  // Drop status i32 from multi-value block result, leaving i64 return value
  bodyByte(0x1A); // drop
  bodyByte(0x0B); // end func
}

export function emitWasmModule(): i32 {
  wasmLen = 0;
  secLen = 0;

  // Wasm magic + version 1
  emitByte(0x00);
  emitByte(0x61);
  emitByte(0x73);
  emitByte(0x6D);
  emitByte(0x01);
  emitByte(0x00);
  emitByte(0x00);
  emitByte(0x00);

  // 1. Type section (id=1):
  // Type 0: (i64, i64) -> (i64) or dynamic per func
  // Type 1: () -> (i64, i32) multi-value block type!
  // Plus one function type per Bril function
  const totalTypes = 2 + gNumFuncs;
  writeUlebSec(<u32>totalTypes);
  // Type 0: (i64, i64) -> i64
  secByte(0x60);
  secByte(2);
  secByte(0x7E);
  secByte(0x7E);
  secByte(1);
  secByte(0x7E);
  // Type 1: () -> (i64, i32) multi-value!
  secByte(0x60);
  secByte(0);
  secByte(2);
  secByte(0x7E);
  secByte(0x7F);
  // Per-function types
  for (let f: i32 = 0; f < gNumFuncs; f++) {
    const argc = <i32>unchecked(fnArgCount[f]);
    secByte(0x60);
    writeUlebSec(<u32>argc);
    for (let k: i32 = 0; k < argc; k++) secByte(0x7E); // i64
    secByte(1);
    secByte(0x7E); // i64
  }
  flushSection(1);

  // 3. Function section (id=3)
  writeUlebSec(<u32>gNumFuncs);
  for (let f: i32 = 0; f < gNumFuncs; f++) {
    writeUlebSec(<u32>(2 + f));
  }
  flushSection(3);

  // 4. Table section (id=4): funcref table (reference-types)
  writeUlebSec(1); // 1 table
  secByte(0x70); // funcref
  secByte(0x00); // min-only limits
  writeUlebSec(<u32>gNumFuncs);
  flushSection(4);

  // 7. Export section (id=7): export func 0 as "main" and table as "tbl"
  writeUlebSec(2);
  // Export "main"
  writeUlebSec(4);
  secByte(109);
  secByte(97);
  secByte(105);
  secByte(110);
  secByte(0x00);
  writeUlebSec(0);
  // Export "tbl"
  writeUlebSec(3);
  secByte(116);
  secByte(98);
  secByte(108);
  secByte(0x01);
  writeUlebSec(0);
  flushSection(7);

  // 9. Element section (id=9): populate funcref table with all functions
  writeUlebSec(1); // 1 segment
  secByte(0x00); // active segment table 0
  secByte(0x41); // i32.const 0
  secByte(0x00);
  secByte(0x0B); // end
  writeUlebSec(<u32>gNumFuncs);
  for (let f: i32 = 0; f < gNumFuncs; f++) {
    writeUlebSec(<u32>f);
  }
  flushSection(9);

  // 10. Code section (id=10)
  writeUlebSec(<u32>gNumFuncs);
  for (let f: i32 = 0; f < gNumFuncs; f++) {
    emitFunctionBody(f);
    writeUlebSec(<u32>bodyLen);
    for (let i: i32 = 0; i < bodyLen; i++) {
      secByte(unchecked(bodyBuf[i]));
    }
  }
  flushSection(10);

  return wasmLen;
}
