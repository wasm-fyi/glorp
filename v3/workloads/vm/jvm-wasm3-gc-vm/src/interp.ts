// JVM Bytecode Interpreter Engine with Call Frame Stack, Exception Table Unwinding,
// Virtual/Interface Dispatch, Type Checks, and Managed Heap GC Triggers.

import * as op from "./opcodes";
import {
  CLS_AIOOB_EXC,
  CLS_ARITH_EXC,
  CLS_CCE_EXC,
  CLS_NPE_EXC,
  codeBuf,
  findExHandler,
  getConst,
  getStatic,
  isSubtype,
  mthArgCount,
  mthCodeOff,
  mthMaxLocals,
  resolveInterface,
  resolveVirtual,
  setStatic,
} from "./classmeta";
import {
  NULL_REF,
  allocIntArray,
  allocObject,
  allocRefArray,
  getArrayElem,
  getField,
  objClassId,
  objCount,
  runGarbageCollect,
  setArrayElem,
  setField,
} from "./heap";

const MAX_FRAMES: i32 = 128;
const MAX_STACK: i32 = 4096;
const MAX_LOCALS: i32 = 2048;

// Frame descriptor (24 bytes each):
//   0: methodId (i32)
//   4: pc (i32, relative to codeOff)
//   8: localsBase (i32)
//  12: stackBase (i32)
//  16: codeOff (i32)
//  20: reserved (i32)
const FR_STRIDE: usize = 24;
const frameBuf: usize = memory.data(128 * 24);
const stackBuf: usize = memory.data(4096 * 4);
const localsBuf: usize = memory.data(2048 * 4);

export let totalOpsExecuted: i32 = 0;
export let totalExceptionsCaught: i32 = 0;
export let totalVirtualCalls: i32 = 0;
export let totalInterfaceCalls: i32 = 0;

export function resetInterpreterStats(): void {
  totalOpsExecuted = 0;
  totalExceptionsCaught = 0;
  totalVirtualCalls = 0;
  totalInterfaceCalls = 0;
}

@inline function readU8(codeOff: i32, pc: i32): i32 {
  return <i32>load<u8>(codeBuf + <usize>(codeOff + pc));
}
@inline function readI8(codeOff: i32, pc: i32): i32 {
  return <i32>load<i8>(codeBuf + <usize>(codeOff + pc));
}
@inline function readI16(codeOff: i32, pc: i32): i32 {
  const hi = <i32>load<i8>(codeBuf + <usize>(codeOff + pc));
  const lo = <i32>load<u8>(codeBuf + <usize>(codeOff + pc + 1));
  return (hi << 8) | lo;
}
@inline function readU16(codeOff: i32, pc: i32): i32 {
  const hi = <i32>load<u8>(codeBuf + <usize>(codeOff + pc));
  const lo = <i32>load<u8>(codeBuf + <usize>(codeOff + pc + 1));
  return (hi << 8) | lo;
}

@inline function push(sp: i32, val: i32): i32 {
  store<i32>(stackBuf + <usize>(sp << 2), val);
  return sp + 1;
}
@inline function popAt(sp: i32): i32 {
  return load<i32>(stackBuf + <usize>((sp - 1) << 2));
}
@inline function getLocal(lbase: i32, idx: i32): i32 {
  return load<i32>(localsBuf + <usize>((lbase + idx) << 2));
}
@inline function setLocal(lbase: i32, idx: i32, val: i32): void {
  store<i32>(localsBuf + <usize>((lbase + idx) << 2), val);
}

function saveFrame(fp: i32, methodId: i32, pc: i32, lbase: i32, sbase: i32, codeOff: i32): void {
  const b = frameBuf + <usize>fp * FR_STRIDE;
  store<i32>(b + 0, methodId);
  store<i32>(b + 4, pc);
  store<i32>(b + 8, lbase);
  store<i32>(b + 12, sbase);
  store<i32>(b + 16, codeOff);
}

/// Execute a static entry method with up to 2 integer arguments and return i32 result.
export function executeMethod(entryMethodId: i32, arg0: i32, arg1: i32): i32 {
  let fp: i32 = 0;
  let methodId: i32 = entryMethodId;
  let pc: i32 = 0;
  let lbase: i32 = 0;
  let sbase: i32 = 0;
  let sp: i32 = 0;
  let codeOff: i32 = mthCodeOff(methodId);
  const entryMaxLoc = mthMaxLocals(methodId);
  memory.fill(localsBuf, 0, <usize>(entryMaxLoc << 2));
  if (mthArgCount(methodId) >= 1) setLocal(0, 0, arg0);
  if (mthArgCount(methodId) >= 2) setLocal(0, 1, arg1);

  let pendingThrow: i32 = 0; // non-zero handle if throwing an exception

  while (true) {
    if (pendingThrow != 0) {
      const thrownHandle = pendingThrow;
      pendingThrow = 0;
      const thrownCls = objClassId(thrownHandle);
      // Unwind frames until a matching exception_table entry is found
      let handled = false;
      while (true) {
        const handlerPc = findExHandler(methodId, pc, thrownCls);
        if (handlerPc >= 0) {
          totalExceptionsCaught++;
          sp = sbase;
          sp = push(sp, thrownHandle);
          pc = handlerPc;
          handled = true;
          break;
        }
        if (fp == 0) {
          return -999999 - thrownCls;
        }
        fp--;
        const fb = frameBuf + <usize>fp * FR_STRIDE;
        methodId = load<i32>(fb + 0);
        pc = load<i32>(fb + 4);
        lbase = load<i32>(fb + 8);
        sbase = load<i32>(fb + 12);
        codeOff = load<i32>(fb + 16);
      }
      if (handled) continue;
    }

    const instrPc = pc;
    const opcode = load<u8>(codeBuf + <usize>(codeOff + pc));
    pc++;
    totalOpsExecuted++;

    switch (opcode) {
      case op.OP_NOP:
        break;
      case op.OP_ACONST_NULL:
        sp = push(sp, NULL_REF);
        break;
      case op.OP_ICONST_M1:
        sp = push(sp, -1);
        break;
      case op.OP_ICONST_0:
        sp = push(sp, 0);
        break;
      case op.OP_ICONST_1:
        sp = push(sp, 1);
        break;
      case op.OP_ICONST_2:
        sp = push(sp, 2);
        break;
      case op.OP_ICONST_3:
        sp = push(sp, 3);
        break;
      case op.OP_ICONST_4:
        sp = push(sp, 4);
        break;
      case op.OP_ICONST_5:
        sp = push(sp, 5);
        break;
      case op.OP_BIPUSH: {
        const v = readI8(codeOff, pc);
        pc += 1;
        sp = push(sp, v);
        break;
      }
      case op.OP_SIPUSH: {
        const v = readI16(codeOff, pc);
        pc += 2;
        sp = push(sp, v);
        break;
      }
      case op.OP_LDC: {
        const idx = readU8(codeOff, pc);
        pc += 1;
        sp = push(sp, getConst(idx));
        break;
      }
      case op.OP_ILOAD:
      case op.OP_ALOAD: {
        const idx = readU8(codeOff, pc);
        pc += 1;
        sp = push(sp, getLocal(lbase, idx));
        break;
      }
      case op.OP_ILOAD_0:
      case op.OP_ALOAD_0:
        sp = push(sp, getLocal(lbase, 0));
        break;
      case op.OP_ILOAD_1:
      case op.OP_ALOAD_1:
        sp = push(sp, getLocal(lbase, 1));
        break;
      case op.OP_ILOAD_2:
      case op.OP_ALOAD_2:
        sp = push(sp, getLocal(lbase, 2));
        break;
      case op.OP_ILOAD_3:
      case op.OP_ALOAD_3:
        sp = push(sp, getLocal(lbase, 3));
        break;

      case op.OP_ISTORE:
      case op.OP_ASTORE: {
        const idx = readU8(codeOff, pc);
        pc += 1;
        const v = popAt(sp);
        sp--;
        setLocal(lbase, idx, v);
        break;
      }
      case op.OP_ISTORE_0:
      case op.OP_ASTORE_0:
        setLocal(lbase, 0, popAt(sp));
        sp--;
        break;
      case op.OP_ISTORE_1:
      case op.OP_ASTORE_1:
        setLocal(lbase, 1, popAt(sp));
        sp--;
        break;
      case op.OP_ISTORE_2:
      case op.OP_ASTORE_2:
        setLocal(lbase, 2, popAt(sp));
        sp--;
        break;
      case op.OP_ISTORE_3:
      case op.OP_ASTORE_3:
        setLocal(lbase, 3, popAt(sp));
        sp--;
        break;

      case op.OP_IALOAD:
      case op.OP_AALOAD: {
        const idx = popAt(sp);
        sp--;
        const arr = popAt(sp);
        sp--;
        if (arr == NULL_REF) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_NPE_EXC);
          break;
        }
        if (idx < 0 || idx >= objCount(arr)) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_AIOOB_EXC);
          break;
        }
        sp = push(sp, getArrayElem(arr, idx));
        break;
      }
      case op.OP_IASTORE:
      case op.OP_AASTORE: {
        const val = popAt(sp);
        sp--;
        const idx = popAt(sp);
        sp--;
        const arr = popAt(sp);
        sp--;
        if (arr == NULL_REF) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_NPE_EXC);
          break;
        }
        if (idx < 0 || idx >= objCount(arr)) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_AIOOB_EXC);
          break;
        }
        setArrayElem(arr, idx, val);
        break;
      }
      case op.OP_ARRAYLENGTH: {
        const arr = popAt(sp);
        sp--;
        if (arr == NULL_REF) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_NPE_EXC);
          break;
        }
        sp = push(sp, objCount(arr));
        break;
      }

      case op.OP_POP:
        sp--;
        break;
      case op.OP_POP2:
        sp -= 2;
        break;
      case op.OP_DUP: {
        const v = popAt(sp);
        sp = push(sp, v);
        break;
      }
      case op.OP_DUP_X1: {
        const v1 = popAt(sp);
        const v2 = popAt(sp - 1);
        store<i32>(stackBuf + <usize>((sp - 2) << 2), v1);
        store<i32>(stackBuf + <usize>((sp - 1) << 2), v2);
        sp = push(sp, v1);
        break;
      }
      case op.OP_SWAP: {
        const v1 = popAt(sp);
        const v2 = popAt(sp - 1);
        store<i32>(stackBuf + <usize>((sp - 1) << 2), v2);
        store<i32>(stackBuf + <usize>((sp - 2) << 2), v1);
        break;
      }

      case op.OP_IADD: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, a + b);
        break;
      }
      case op.OP_ISUB: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, a - b);
        break;
      }
      case op.OP_IMUL: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, a * b);
        break;
      }
      case op.OP_IDIV: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        if (b == 0) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_ARITH_EXC);
          break;
        }
        sp = push(sp, (a == -2147483648 && b == -1) ? a : (a / b));
        break;
      }
      case op.OP_IREM: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        if (b == 0) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_ARITH_EXC);
          break;
        }
        sp = push(sp, (a == -2147483648 && b == -1) ? 0 : (a % b));
        break;
      }
      case op.OP_INEG: {
        const a = popAt(sp); sp--;
        sp = push(sp, -a);
        break;
      }
      case op.OP_ISHL: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, a << (b & 31));
        break;
      }
      case op.OP_ISHR: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, a >> (b & 31));
        break;
      }
      case op.OP_IUSHR: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, <i32>((<u32>a) >>> (b & 31)));
        break;
      }
      case op.OP_IAND: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, a & b);
        break;
      }
      case op.OP_IOR: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, a | b);
        break;
      }
      case op.OP_IXOR: {
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        sp = push(sp, a ^ b);
        break;
      }
      case op.OP_IINC: {
        const idx = readU8(codeOff, pc);
        const delta = readI8(codeOff, pc + 1);
        pc += 2;
        setLocal(lbase, idx, getLocal(lbase, idx) + delta);
        break;
      }

      case op.OP_IFEQ: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        if (v == 0) pc = instrPc + off;
        break;
      }
      case op.OP_IFNE: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        if (v != 0) pc = instrPc + off;
        break;
      }
      case op.OP_IFLT: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        if (v < 0) pc = instrPc + off;
        break;
      }
      case op.OP_IFGE: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        if (v >= 0) pc = instrPc + off;
        break;
      }
      case op.OP_IFGT: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        if (v > 0) pc = instrPc + off;
        break;
      }
      case op.OP_IFLE: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        if (v <= 0) pc = instrPc + off;
        break;
      }
      case op.OP_IF_ICMPEQ:
      case op.OP_IF_ACMPEQ: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        if (a == b) pc = instrPc + off;
        break;
      }
      case op.OP_IF_ICMPNE:
      case op.OP_IF_ACMPNE: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        if (a != b) pc = instrPc + off;
        break;
      }
      case op.OP_IF_ICMPLT: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        if (a < b) pc = instrPc + off;
        break;
      }
      case op.OP_IF_ICMPGE: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        if (a >= b) pc = instrPc + off;
        break;
      }
      case op.OP_IF_ICMPGT: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        if (a > b) pc = instrPc + off;
        break;
      }
      case op.OP_IF_ICMPLE: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const b = popAt(sp); sp--;
        const a = popAt(sp); sp--;
        if (a <= b) pc = instrPc + off;
        break;
      }
      case op.OP_IFNULL: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        if (v == NULL_REF) pc = instrPc + off;
        break;
      }
      case op.OP_IFNONNULL: {
        const off = readI16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        if (v != NULL_REF) pc = instrPc + off;
        break;
      }
      case op.OP_GOTO: {
        const off = readI16(codeOff, pc);
        pc = instrPc + off;
        break;
      }
      case op.OP_TABLESWITCH: {
        // Compact tableswitch: defaultOff(i16), low(i16), high(i16), offsets[high-low+1](i16)
        const defOff = readI16(codeOff, pc);
        const low = readI16(codeOff, pc + 2);
        const high = readI16(codeOff, pc + 4);
        const key = popAt(sp); sp--;
        if (key < low || key > high) {
          pc = instrPc + defOff;
        } else {
          const entryOff = readI16(codeOff, pc + 6 + ((key - low) << 1));
          pc = instrPc + entryOff;
        }
        break;
      }

      case op.OP_GETSTATIC: {
        const idx = readU16(codeOff, pc);
        pc += 2;
        sp = push(sp, getStatic(idx));
        break;
      }
      case op.OP_PUTSTATIC: {
        const idx = readU16(codeOff, pc);
        pc += 2;
        const v = popAt(sp); sp--;
        setStatic(idx, v);
        break;
      }
      case op.OP_GETFIELD: {
        const fidx = readU16(codeOff, pc);
        pc += 2;
        const obj = popAt(sp); sp--;
        if (obj == NULL_REF) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_NPE_EXC);
          break;
        }
        sp = push(sp, getField(obj, fidx));
        break;
      }
      case op.OP_PUTFIELD: {
        const fidx = readU16(codeOff, pc);
        pc += 2;
        const val = popAt(sp); sp--;
        const obj = popAt(sp); sp--;
        if (obj == NULL_REF) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_NPE_EXC);
          break;
        }
        setField(obj, fidx, val);
        break;
      }

      case op.OP_NEW: {
        const clsId = readU16(codeOff, pc);
        pc += 2;
        sp = push(sp, allocObject(clsId));
        break;
      }
      case op.OP_NEWARRAY: {
        const len = popAt(sp); sp--;
        sp = push(sp, allocIntArray(len < 0 ? 0 : len));
        break;
      }
      case op.OP_ANEWARRAY: {
        const elemCls = readU16(codeOff, pc);
        pc += 2;
        const len = popAt(sp); sp--;
        sp = push(sp, allocRefArray(elemCls, len < 0 ? 0 : len));
        break;
      }
      case op.OP_INSTANCEOF: {
        const targetCls = readU16(codeOff, pc);
        pc += 2;
        const obj = popAt(sp); sp--;
        if (obj == NULL_REF) {
          sp = push(sp, 0);
        } else {
          sp = push(sp, isSubtype(objClassId(obj), targetCls) ? 1 : 0);
        }
        break;
      }
      case op.OP_CHECKCAST: {
        const targetCls = readU16(codeOff, pc);
        pc += 2;
        const obj = popAt(sp);
        if (obj != NULL_REF && !isSubtype(objClassId(obj), targetCls)) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_CCE_EXC);
        }
        break;
      }
      case op.OP_ATHROW: {
        const exc = popAt(sp); sp--;
        pc = instrPc;
        pendingThrow = exc == NULL_REF ? allocObject(CLS_NPE_EXC) : exc;
        break;
      }

      case op.OP_INVOKESTATIC:
      case op.OP_INVOKESPECIAL: {
        const targetM = readU16(codeOff, pc);
        pc += 2;
        const argc = mthArgCount(targetM);
        if (opcode == op.OP_INVOKESPECIAL) {
          const recv = load<i32>(stackBuf + <usize>((sp - argc) << 2));
          if (recv == NULL_REF) {
            pc = instrPc;
            pendingThrow = allocObject(CLS_NPE_EXC);
            break;
          }
        }
        saveFrame(fp, methodId, pc, lbase, sbase, codeOff);
        const newLbase = lbase + mthMaxLocals(methodId);
        const newMaxLoc = mthMaxLocals(targetM);
        memory.fill(localsBuf + <usize>(newLbase << 2), 0, <usize>(newMaxLoc << 2));
        for (let i: i32 = argc - 1; i >= 0; i--) {
          sp--;
          setLocal(newLbase, i, load<i32>(stackBuf + <usize>(sp << 2)));
        }
        fp++;
        methodId = targetM;
        lbase = newLbase;
        sbase = sp;
        codeOff = mthCodeOff(targetM);
        pc = 0;
        break;
      }

      case op.OP_INVOKEVIRTUAL: {
        // Operand: u8 vtableSlot, u8 argCount (includes `this`)
        const vslot = readU8(codeOff, pc);
        const argc = readU8(codeOff, pc + 1);
        pc += 2;
        const recv = load<i32>(stackBuf + <usize>((sp - argc) << 2));
        if (recv == NULL_REF) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_NPE_EXC);
          break;
        }
        totalVirtualCalls++;
        const targetM = resolveVirtual(objClassId(recv), vslot);
        saveFrame(fp, methodId, pc, lbase, sbase, codeOff);
        const newLbase = lbase + mthMaxLocals(methodId);
        const newMaxLoc = mthMaxLocals(targetM);
        memory.fill(localsBuf + <usize>(newLbase << 2), 0, <usize>(newMaxLoc << 2));
        for (let i: i32 = argc - 1; i >= 0; i--) {
          sp--;
          setLocal(newLbase, i, load<i32>(stackBuf + <usize>(sp << 2)));
        }
        fp++;
        methodId = targetM;
        lbase = newLbase;
        sbase = sp;
        codeOff = mthCodeOff(targetM);
        pc = 0;
        break;
      }

      case op.OP_INVOKEINTERFACE: {
        // Operand: u8 ifaceId, u8 islot, u8 argCount (includes `this`)
        const ifaceId = readU8(codeOff, pc);
        const islot = readU8(codeOff, pc + 1);
        const argc = readU8(codeOff, pc + 2);
        pc += 3;
        const recv = load<i32>(stackBuf + <usize>((sp - argc) << 2));
        if (recv == NULL_REF) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_NPE_EXC);
          break;
        }
        totalInterfaceCalls++;
        const targetM = resolveInterface(objClassId(recv), ifaceId, islot);
        if (targetM < 0) {
          pc = instrPc;
          pendingThrow = allocObject(CLS_CCE_EXC);
          break;
        }
        saveFrame(fp, methodId, pc, lbase, sbase, codeOff);
        const newLbase = lbase + mthMaxLocals(methodId);
        const newMaxLoc = mthMaxLocals(targetM);
        memory.fill(localsBuf + <usize>(newLbase << 2), 0, <usize>(newMaxLoc << 2));
        for (let i: i32 = argc - 1; i >= 0; i--) {
          sp--;
          setLocal(newLbase, i, load<i32>(stackBuf + <usize>(sp << 2)));
        }
        fp++;
        methodId = targetM;
        lbase = newLbase;
        sbase = sp;
        codeOff = mthCodeOff(targetM);
        pc = 0;
        break;
      }

      case op.OP_IRETURN:
      case op.OP_ARETURN: {
        const retVal = popAt(sp);
        if (fp == 0) {
          return retVal;
        }
        sp = sbase;
        fp--;
        const fb = frameBuf + <usize>fp * FR_STRIDE;
        methodId = load<i32>(fb + 0);
        pc = load<i32>(fb + 4);
        lbase = load<i32>(fb + 8);
        sbase = load<i32>(fb + 12);
        codeOff = load<i32>(fb + 16);
        sp = push(sp, retVal);
        break;
      }

      case op.OP_RETURN: {
        if (fp == 0) {
          return 0;
        }
        sp = sbase;
        fp--;
        const fb = frameBuf + <usize>fp * FR_STRIDE;
        methodId = load<i32>(fb + 0);
        pc = load<i32>(fb + 4);
        lbase = load<i32>(fb + 8);
        sbase = load<i32>(fb + 12);
        codeOff = load<i32>(fb + 16);
        break;
      }

      case op.OP_GC_HINT: {
        const totalLocals = lbase + mthMaxLocals(methodId);
        const res = runGarbageCollect(stackBuf, sp, localsBuf, totalLocals, 0, 0);
        sp = push(sp, res);
        break;
      }

      default:
        return -777777;
    }
  }
}
