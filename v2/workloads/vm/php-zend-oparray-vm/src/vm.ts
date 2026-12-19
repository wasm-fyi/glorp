import { arenaAlloc, arenaCalloc } from "./arena";
import {
  IS_CONST,
  IS_UNUSED,
  ZEND_ADD,
  ZEND_ADD_ARRAY_ELEMENT,
  ZEND_ARRAY_MERGE,
  ZEND_ASSIGN,
  ZEND_ASSIGN_ADD,
  ZEND_ASSIGN_DIM,
  ZEND_ASSIGN_DIM_OP_ADD,
  ZEND_CONCAT,
  ZEND_COUNT,
  ZEND_DIV,
  ZEND_DO_FCALL,
  ZEND_FE_FETCH_R,
  ZEND_FE_RESET_R,
  ZEND_INIT_ARRAY,
  ZEND_INIT_FCALL,
  ZEND_IS_EQUAL,
  ZEND_IS_IDENTICAL,
  ZEND_IS_SMALLER,
  ZEND_IS_SMALLER_OR_EQUAL,
  ZEND_JMP,
  ZEND_JMPNZ,
  ZEND_JMPZ,
  ZEND_MOD,
  ZEND_MUL,
  ZEND_RETURN,
  ZEND_SEND_VAL,
  ZEND_STRLEN,
  ZEND_SUB,
  ZEND_FETCH_DIM_R,
  ZendOpArray,
} from "./op_array";
import {
  zendArrayAppend,
  zendArrayCount,
  zendArrayCreate,
  zendArrayIndexFind,
  zendArrayIndexUpdate,
  zendArrayMerge,
  zendArraySeparate,
  zendArraySlotKeyInt,
  zendArraySlotKeyStr,
  zendArraySlotVal,
  zendArrayStrFind,
  zendArrayStrUpdate,
  zendArrayUsed,
} from "./zend_array";
import {
  IS_ARRAY,
  IS_LONG,
  IS_STRING,
  IS_UNDEF,
  ZVAL_SIZE,
  zstrConcat,
  zvalAssign,
  zvalCopyValue,
  zvalEqual,
  zvalGetArrPtr,
  zvalGetBool,
  zvalGetLong,
  zvalGetStrPtr,
  zvalGetType,
  zvalIdentical,
  zvalSetArray,
  zvalSetBool,
  zvalSetLong,
  zvalSetNull,
  zvalSetString,
} from "./zval";

export let gExecutedOps: u64 = 0;

export function vmResetCounters(): void {
  gExecutedOps = 0;
}

class ExecuteData {
  opArray: ZendOpArray;
  slots: usize;
  fePos: u32 = 0;
  feArr: usize = 0;

  constructor(opArray: ZendOpArray, slots: usize) {
    this.opArray = opArray;
    this.slots = slots;
  }
}

function resolveOp(ed: ExecuteData, opType: u8, idx: i32): usize {
  if (opType == IS_UNUSED || idx < 0) return 0;
  if (opType == IS_CONST) {
    return ed.opArray.constZvals + <usize>idx * ZVAL_SIZE;
  }
  return ed.slots + <usize>idx * ZVAL_SIZE;
}

export function executeOpArray(
  table: Array<ZendOpArray>,
  fnId: i32,
  argPtrs: Array<usize>,
  retDst: usize,
  depth: i32
): void {
  if (depth > 48) unreachable();
  const oa = table[fnId];
  const slots = arenaCalloc(<usize>oa.lastVar * ZVAL_SIZE);
  for (let i = 0; i < oa.numArgs && i < argPtrs.length; i++) {
    zvalCopyValue(slots + <usize>i * ZVAL_SIZE, argPtrs[i]);
  }
  const ed = new ExecuteData(oa, slots);
  const pendingArgs = new Array<usize>();
  let pendingCallee: i32 = -1;

  let pc: i32 = 0;
  const ops = oa.ops;
  while (pc < ops.length) {
    gExecutedOps++;
    const op = ops[pc];
    const p1 = resolveOp(ed, op.op1Type, op.op1);
    const p2 = resolveOp(ed, op.op2Type, op.op2);
    const pr = resolveOp(ed, op.resType, op.res);

    switch (op.opcode) {
      case ZEND_ASSIGN: {
        zvalAssign(p1, p2);
        if (pr != 0) zvalAssign(pr, p1);
        break;
      }
      case ZEND_ASSIGN_ADD: {
        const sum = zvalGetLong(p1) + zvalGetLong(p2);
        zvalSetLong(p1, sum);
        if (pr != 0) zvalSetLong(pr, sum);
        break;
      }
      case ZEND_ADD: {
        zvalSetLong(pr, zvalGetLong(p1) + zvalGetLong(p2));
        break;
      }
      case ZEND_SUB: {
        zvalSetLong(pr, zvalGetLong(p1) - zvalGetLong(p2));
        break;
      }
      case ZEND_MUL: {
        zvalSetLong(pr, zvalGetLong(p1) * zvalGetLong(p2));
        break;
      }
      case ZEND_DIV: {
        const d = zvalGetLong(p2);
        zvalSetLong(pr, d != 0 ? zvalGetLong(p1) / d : 0);
        break;
      }
      case ZEND_MOD: {
        const d = zvalGetLong(p2);
        zvalSetLong(pr, d != 0 ? zvalGetLong(p1) % d : 0);
        break;
      }
      case ZEND_CONCAT: {
        if (zvalGetType(p1) == IS_STRING && zvalGetType(p2) == IS_STRING) {
          const s = zstrConcat(zvalGetStrPtr(p1), zvalGetStrPtr(p2));
          zvalSetString(pr, s);
        } else {
          zvalSetNull(pr);
        }
        break;
      }
      case ZEND_IS_EQUAL: {
        zvalSetBool(pr, zvalEqual(p1, p2));
        break;
      }
      case ZEND_IS_IDENTICAL: {
        zvalSetBool(pr, zvalIdentical(p1, p2));
        break;
      }
      case ZEND_IS_SMALLER: {
        zvalSetBool(pr, zvalGetLong(p1) < zvalGetLong(p2));
        break;
      }
      case ZEND_IS_SMALLER_OR_EQUAL: {
        zvalSetBool(pr, zvalGetLong(p1) <= zvalGetLong(p2));
        break;
      }
      case ZEND_JMP: {
        pc = op.op1;
        continue;
      }
      case ZEND_JMPZ: {
        if (!zvalGetBool(p1)) {
          pc = op.op2;
          continue;
        }
        break;
      }
      case ZEND_JMPNZ: {
        if (zvalGetBool(p1)) {
          pc = op.op2;
          continue;
        }
        break;
      }
      case ZEND_INIT_ARRAY: {
        const arr = zendArrayCreate(op.ext > 0 ? op.ext : 8, true);
        zvalSetArray(pr, arr);
        if (p1 != 0) {
          if (p2 != 0 && zvalGetType(p2) == IS_STRING) {
            zendArrayStrUpdate(arr, zvalGetStrPtr(p2), p1);
          } else if (p2 != 0 && zvalGetType(p2) == IS_LONG) {
            zendArrayIndexUpdate(arr, zvalGetLong(p2), p1);
          } else {
            zendArrayAppend(arr, p1);
          }
        }
        break;
      }
      case ZEND_ADD_ARRAY_ELEMENT: {
        const arr = zvalGetArrPtr(pr);
        if (p2 != 0 && zvalGetType(p2) == IS_STRING) {
          zendArrayStrUpdate(arr, zvalGetStrPtr(p2), p1);
        } else if (p2 != 0 && zvalGetType(p2) == IS_LONG) {
          zendArrayIndexUpdate(arr, zvalGetLong(p2), p1);
        } else {
          zendArrayAppend(arr, p1);
        }
        break;
      }
      case ZEND_FETCH_DIM_R: {
        if (zvalGetType(p1) != IS_ARRAY) {
          zvalSetNull(pr);
          break;
        }
        const arr = zvalGetArrPtr(p1);
        let found: usize = 0;
        if (zvalGetType(p2) == IS_STRING) {
          found = zendArrayStrFind(arr, zvalGetStrPtr(p2));
        } else {
          found = zendArrayIndexFind(arr, zvalGetLong(p2));
        }
        if (found != 0) {
          zvalAssign(pr, found);
        } else {
          zvalSetNull(pr);
        }
        break;
      }
      case ZEND_ASSIGN_DIM: {
        if (zvalGetType(p1) != IS_ARRAY) {
          zvalSetArray(p1, zendArrayCreate(8, true));
        }
        const arr = zendArraySeparate(p1);
        if (p2 == 0) {
          zendArrayAppend(arr, pr);
        } else if (zvalGetType(p2) == IS_STRING) {
          zendArrayStrUpdate(arr, zvalGetStrPtr(p2), pr);
        } else {
          zendArrayIndexUpdate(arr, zvalGetLong(p2), pr);
        }
        break;
      }
      case ZEND_ASSIGN_DIM_OP_ADD: {
        const arr = zendArraySeparate(p1);
        let cur: usize = 0;
        if (zvalGetType(p2) == IS_STRING) {
          cur = zendArrayStrFind(arr, zvalGetStrPtr(p2));
        } else {
          cur = zendArrayIndexFind(arr, zvalGetLong(p2));
        }
        const newVal = arenaAlloc(ZVAL_SIZE);
        zvalSetLong(newVal, (cur != 0 ? zvalGetLong(cur) : 0) + zvalGetLong(pr));
        if (zvalGetType(p2) == IS_STRING) {
          zendArrayStrUpdate(arr, zvalGetStrPtr(p2), newVal);
        } else {
          zendArrayIndexUpdate(arr, zvalGetLong(p2), newVal);
        }
        break;
      }
      case ZEND_FE_RESET_R: {
        if (zvalGetType(p1) == IS_ARRAY) {
          ed.feArr = zvalGetArrPtr(p1);
          ed.fePos = 0;
          if (zendArrayCount(ed.feArr) == 0) {
            pc = op.op2;
            continue;
          }
        } else {
          ed.feArr = 0;
          pc = op.op2;
          continue;
        }
        break;
      }
      case ZEND_FE_FETCH_R: {
        const arr = ed.feArr;
        const nUsed = zendArrayUsed(arr);
        let found: usize = 0;
        let foundPos: u32 = 0;
        while (ed.fePos < nUsed) {
          const pos = ed.fePos++;
          const zv = zendArraySlotVal(arr, pos);
          if (zvalGetType(zv) != IS_UNDEF) {
            found = zv;
            foundPos = pos;
            break;
          }
        }
        if (found == 0) {
          pc = op.op2;
          continue;
        }
        zvalAssign(pr, found);
        if (p2 != 0) {
          const ks = zendArraySlotKeyStr(arr, foundPos);
          if (ks != 0) {
            zvalSetString(p2, ks);
          } else {
            zvalSetLong(p2, zendArraySlotKeyInt(arr, foundPos));
          }
        }
        break;
      }
      case ZEND_INIT_FCALL: {
        pendingCallee = op.op1;
        pendingArgs.length = 0;
        break;
      }
      case ZEND_SEND_VAL: {
        const copySlot = arenaAlloc(ZVAL_SIZE);
        zvalCopyValue(copySlot, p1);
        pendingArgs.push(copySlot);
        break;
      }
      case ZEND_DO_FCALL: {
        const tmpRet = arenaCalloc(ZVAL_SIZE);
        executeOpArray(table, pendingCallee, pendingArgs, tmpRet, depth + 1);
        if (pr != 0) {
          zvalAssign(pr, tmpRet);
        }
        pendingArgs.length = 0;
        break;
      }
      case ZEND_RETURN: {
        if (retDst != 0) {
          if (p1 != 0) {
            zvalAssign(retDst, p1);
          } else {
            zvalSetNull(retDst);
          }
        }
        return;
      }
      case ZEND_COUNT: {
        if (zvalGetType(p1) == IS_ARRAY) {
          zvalSetLong(pr, <i64>zendArrayCount(zvalGetArrPtr(p1)));
        } else {
          zvalSetLong(pr, 0);
        }
        break;
      }
      case ZEND_STRLEN: {
        if (zvalGetType(p1) == IS_STRING) {
          zvalSetLong(pr, <i64>load<u32>(zvalGetStrPtr(p1), 8));
        } else {
          zvalSetLong(pr, 0);
        }
        break;
      }
      case ZEND_ARRAY_MERGE: {
        if (zvalGetType(p1) == IS_ARRAY && zvalGetType(p2) == IS_ARRAY) {
          const merged = zendArrayMerge(zvalGetArrPtr(p1), zvalGetArrPtr(p2));
          zvalSetArray(pr, merged);
        } else {
          zvalSetNull(pr);
        }
        break;
      }
    }
    pc++;
  }
}
