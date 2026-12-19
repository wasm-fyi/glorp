import { dispatchBuiltin } from "./builtins";
import {
  MAX_COMP_FRAMES,
  MAX_LIST_LEN,
  VAL_BOOL,
  VAL_DOUBLE,
  VAL_DUR,
  VAL_ERR,
  VAL_INT,
  VAL_LIST,
  VAL_MAP,
  VAL_NULL,
  VAL_STR,
  VAL_TIME,
  VAL_UINT,
  listItemF64,
  listItemI64,
  listItemKind,
  listItemRef,
  listLen,
  locF64,
  locI64,
  locKind,
  locRef,
  mapFind,
  mapValF64,
  mapValI64,
  mapValKind,
  mapValRef,
  popIdx,
  pushVal,
  setSp,
  sp,
  stkF64,
  stkI64,
  stkKind,
  stkRef,
  strPool,
} from "./types";

// CEL VM Opcodes
export const OP_HALT: u8 = 0;
export const OP_PUSH_BOOL: u8 = 1;
export const OP_PUSH_INT: u8 = 2;
export const OP_PUSH_DBL: u8 = 3;
export const OP_PUSH_STR: u8 = 4;
export const OP_PUSH_LOCAL: u8 = 5;
export const OP_STORE_LOCAL: u8 = 6;
export const OP_SELECT_FIELD: u8 = 7; // stack: [map] -> [map[field_str_id]]
export const OP_IN_LIST: u8 = 8;      // stack: [elem, list] -> [bool]
export const OP_EQ: u8 = 9;
export const OP_NE: u8 = 10;
export const OP_LT: u8 = 11;
export const OP_LE: u8 = 12;
export const OP_GT: u8 = 13;
export const OP_GE: u8 = 14;
export const OP_ADD: u8 = 15;
export const OP_SUB: u8 = 16;
export const OP_MUL: u8 = 17;
export const OP_DIV: u8 = 18;
export const OP_AND: u8 = 19;         // CEL commutative error-absorbing &&
export const OP_OR: u8 = 20;          // CEL commutative error-absorbing ||
export const OP_NOT: u8 = 21;
export const OP_TERNARY: u8 = 22;     // stack: [cond, tval, fval] -> [res]
export const OP_CALL_BUILTIN: u8 = 23;
export const OP_COMP_INIT: u8 = 24;   // opA=kind(0:all,1:exists,2:exists_one,3:count_filter), opB=iter_local, opC=accu_local
export const OP_COMP_NEXT: u8 = 25;   // jump to imm if done
export const OP_COMP_STEP: u8 = 26;   // consume loop body result, update accu, jump to loop_head=imm
export const OP_COMP_END: u8 = 27;    // push accu_local

export const COMP_ALL: i32 = 0;
export const COMP_EXISTS: i32 = 1;
export const COMP_EXISTS_ONE: i32 = 2;
export const COMP_COUNT_FILTER: i32 = 3;

export class CelProgram {
  ops: Array<u8> = new Array<u8>();
  a: Array<i32> = new Array<i32>();
  b: Array<i32> = new Array<i32>();
  imm: Array<i64> = new Array<i64>();
  fimm: Array<f64> = new Array<f64>();

  emit(op: u8, argA: i32 = 0, argB: i32 = 0, immVal: i64 = 0, fVal: f64 = 0.0): i32 {
    const idx = this.ops.length;
    this.ops.push(op);
    this.a.push(argA);
    this.b.push(argB);
    this.imm.push(immVal);
    this.fimm.push(fVal);
    return idx;
  }

  patchImm(idx: i32, val: i64): void {
    this.imm[idx] = val;
  }
}

// Comprehension frame state arrays
const cfMode = new StaticArray<i32>(MAX_COMP_FRAMES);
const cfListId = new StaticArray<i32>(MAX_COMP_FRAMES);
const cfIdx = new StaticArray<i32>(MAX_COMP_FRAMES);
const cfLen = new StaticArray<i32>(MAX_COMP_FRAMES);
const cfIterLoc = new StaticArray<i32>(MAX_COMP_FRAMES);
const cfAccuLoc = new StaticArray<i32>(MAX_COMP_FRAMES);
const cfSteps = new StaticArray<i32>(MAX_COMP_FRAMES);

export let totalStepsExecuted: u64 = 0;

export function resetVmCounters(): void {
  totalStepsExecuted = 0;
}

function valuesEqual(
  k1: u8, i1: i64, f1: f64, r1: i32,
  k2: u8, i2: i64, f2: f64, r2: i32
): bool {
  if (k1 != k2) {
    if ((k1 == VAL_INT && k2 == VAL_DOUBLE) || (k1 == VAL_DOUBLE && k2 == VAL_INT)) {
      const a: f64 = k1 == VAL_DOUBLE ? f1 : f64(i1);
      const b: f64 = k2 == VAL_DOUBLE ? f2 : f64(i2);
      return a == b;
    }
    return false;
  }
  if (k1 == VAL_STR) return strPool[r1] == strPool[r2];
  if (k1 == VAL_DOUBLE) return f1 == f2;
  if (k1 == VAL_LIST || k1 == VAL_MAP) return r1 == r2;
  return i1 == i2;
}

function compareOrder(
  k1: u8, i1: i64, f1: f64,
  k2: u8, i2: i64, f2: f64
): i32 {
  if (k1 == VAL_DOUBLE || k2 == VAL_DOUBLE) {
    const a: f64 = k1 == VAL_DOUBLE ? f1 : f64(i1);
    const b: f64 = k2 == VAL_DOUBLE ? f2 : f64(i2);
    if (a < b) return -1;
    if (a > b) return 1;
    return 0;
  }
  if (i1 < i2) return -1;
  if (i1 > i2) return 1;
  return 0;
}

export function runCelProgram(prog: CelProgram, requestMapId: i32, stepBudget: i32 = 4096): i64 {
  setSp(0);
  // local 0 = `request`
  locKind[0] = VAL_MAP;
  locI64[0] = 0;
  locF64[0] = 0.0;
  locRef[0] = requestMapId;

  let compSp: i32 = 0;
  let pc: i32 = 0;
  let steps: i32 = 0;
  const n = prog.ops.length;

  while (pc < n && steps < stepBudget) {
    const op = prog.ops[pc];
    const argA = prog.a[pc];
    const argB = prog.b[pc];
    const imm = prog.imm[pc];
    const fimm = prog.fimm[pc];
    pc++;
    steps++;
    totalStepsExecuted++;

    switch (op) {
      case OP_HALT:
        pc = n;
        break;
      case OP_PUSH_BOOL:
        pushVal(VAL_BOOL, imm, 0.0, 0);
        break;
      case OP_PUSH_INT:
        pushVal(VAL_INT, imm, 0.0, 0);
        break;
      case OP_PUSH_DBL:
        pushVal(VAL_DOUBLE, 0, fimm, 0);
        break;
      case OP_PUSH_STR:
        pushVal(VAL_STR, 0, 0.0, argA);
        break;
      case OP_PUSH_LOCAL:
        pushVal(locKind[argA], locI64[argA], locF64[argA], locRef[argA]);
        break;
      case OP_STORE_LOCAL: {
        const i = popIdx();
        locKind[argA] = stkKind[i];
        locI64[argA] = stkI64[i];
        locF64[argA] = stkF64[i];
        locRef[argA] = stkRef[i];
        break;
      }
      case OP_SELECT_FIELD: {
        const i = popIdx();
        if (stkKind[i] == VAL_ERR) {
          pushVal(VAL_ERR, stkI64[i], 0.0, 0);
        } else if (stkKind[i] != VAL_MAP) {
          pushVal(VAL_ERR, 10, 0.0, 0);
        } else {
          const entry = mapFind(stkRef[i], argA);
          if (entry < 0) {
            pushVal(VAL_ERR, 11, 0.0, 0);
          } else {
            pushVal(mapValKind[entry], mapValI64[entry], mapValF64[entry], mapValRef[entry]);
          }
        }
        break;
      }
      case OP_IN_LIST: {
        const il = popIdx();
        const ie = popIdx();
        if (stkKind[ie] == VAL_ERR || stkKind[il] == VAL_ERR) {
          pushVal(VAL_ERR, 12, 0.0, 0);
        } else if (stkKind[il] != VAL_LIST) {
          pushVal(VAL_ERR, 13, 0.0, 0);
        } else {
          const lid = stkRef[il];
          const len = listLen[lid];
          const base = lid * MAX_LIST_LEN;
          let found = false;
          for (let j = 0; j < len; j++) {
            const idx = base + j;
            if (valuesEqual(
              stkKind[ie], stkI64[ie], stkF64[ie], stkRef[ie],
              listItemKind[idx], listItemI64[idx], listItemF64[idx], listItemRef[idx]
            )) {
              found = true;
              break;
            }
          }
          pushVal(VAL_BOOL, found ? 1 : 0, 0.0, 0);
        }
        break;
      }
      case OP_EQ:
      case OP_NE: {
        const ib = popIdx();
        const ia = popIdx();
        if (stkKind[ia] == VAL_ERR || stkKind[ib] == VAL_ERR) {
          pushVal(VAL_ERR, 14, 0.0, 0);
        } else {
          const eq = valuesEqual(
            stkKind[ia], stkI64[ia], stkF64[ia], stkRef[ia],
            stkKind[ib], stkI64[ib], stkF64[ib], stkRef[ib]
          );
          pushVal(VAL_BOOL, (op == OP_EQ ? eq : !eq) ? 1 : 0, 0.0, 0);
        }
        break;
      }
      case OP_LT:
      case OP_LE:
      case OP_GT:
      case OP_GE: {
        const ib = popIdx();
        const ia = popIdx();
        const ka = stkKind[ia];
        const kb = stkKind[ib];
        if (ka == VAL_ERR || kb == VAL_ERR) {
          pushVal(VAL_ERR, 15, 0.0, 0);
        } else {
          const cmp = compareOrder(ka, stkI64[ia], stkF64[ia], kb, stkI64[ib], stkF64[ib]);
          let res = false;
          if (op == OP_LT) res = cmp < 0;
          else if (op == OP_LE) res = cmp <= 0;
          else if (op == OP_GT) res = cmp > 0;
          else res = cmp >= 0;
          pushVal(VAL_BOOL, res ? 1 : 0, 0.0, 0);
        }
        break;
      }
      case OP_ADD:
      case OP_SUB:
      case OP_MUL:
      case OP_DIV: {
        const ib = popIdx();
        const ia = popIdx();
        const ka = stkKind[ia];
        const kb = stkKind[ib];
        if (ka == VAL_ERR || kb == VAL_ERR) {
          pushVal(VAL_ERR, 16, 0.0, 0);
        } else if (ka == VAL_DOUBLE || kb == VAL_DOUBLE) {
          const a = ka == VAL_DOUBLE ? stkF64[ia] : f64(stkI64[ia]);
          const b = kb == VAL_DOUBLE ? stkF64[ib] : f64(stkI64[ib]);
          if (op == OP_DIV && b == 0.0) {
            pushVal(VAL_ERR, 17, 0.0, 0);
          } else {
            let v: f64 = 0.0;
            if (op == OP_ADD) v = a + b;
            else if (op == OP_SUB) v = a - b;
            else if (op == OP_MUL) v = a * b;
            else v = a / b;
            pushVal(VAL_DOUBLE, 0, v, 0);
          }
        } else {
          const a = stkI64[ia];
          const b = stkI64[ib];
          if (op == OP_DIV && b == 0) {
            pushVal(VAL_ERR, 18, 0.0, 0);
          } else {
            let v: i64 = 0;
            if (op == OP_ADD) v = a + b;
            else if (op == OP_SUB) v = a - b;
            else if (op == OP_MUL) v = a * b;
            else v = a / b;
            const outK: u8 = (ka == VAL_TIME || kb == VAL_TIME)
              ? VAL_TIME
              : (ka == VAL_DUR ? VAL_DUR : VAL_INT);
            pushVal(outK, v, 0.0, 0);
          }
        }
        break;
      }
      case OP_AND: {
        const ib = popIdx();
        const ia = popIdx();
        const ka = stkKind[ia];
        const kb = stkKind[ib];
        const aFalse = (ka == VAL_BOOL && stkI64[ia] == 0);
        const bFalse = (kb == VAL_BOOL && stkI64[ib] == 0);
        if (aFalse || bFalse) {
          pushVal(VAL_BOOL, 0, 0.0, 0);
        } else if (ka == VAL_BOOL && kb == VAL_BOOL) {
          pushVal(VAL_BOOL, 1, 0.0, 0);
        } else {
          pushVal(VAL_ERR, 20, 0.0, 0);
        }
        break;
      }
      case OP_OR: {
        const ib = popIdx();
        const ia = popIdx();
        const ka = stkKind[ia];
        const kb = stkKind[ib];
        const aTrue = (ka == VAL_BOOL && stkI64[ia] != 0);
        const bTrue = (kb == VAL_BOOL && stkI64[ib] != 0);
        if (aTrue || bTrue) {
          pushVal(VAL_BOOL, 1, 0.0, 0);
        } else if (ka == VAL_BOOL && kb == VAL_BOOL) {
          pushVal(VAL_BOOL, 0, 0.0, 0);
        } else {
          pushVal(VAL_ERR, 21, 0.0, 0);
        }
        break;
      }
      case OP_NOT: {
        const ia = popIdx();
        if (stkKind[ia] != VAL_BOOL) {
          pushVal(VAL_ERR, 22, 0.0, 0);
        } else {
          pushVal(VAL_BOOL, stkI64[ia] == 0 ? 1 : 0, 0.0, 0);
        }
        break;
      }
      case OP_TERNARY: {
        const ifv = popIdx();
        const itv = popIdx();
        const ic = popIdx();
        if (stkKind[ic] != VAL_BOOL) {
          pushVal(VAL_ERR, 23, 0.0, 0);
        } else if (stkI64[ic] != 0) {
          pushVal(stkKind[itv], stkI64[itv], stkF64[itv], stkRef[itv]);
        } else {
          pushVal(stkKind[ifv], stkI64[ifv], stkF64[ifv], stkRef[ifv]);
        }
        break;
      }
      case OP_CALL_BUILTIN:
        dispatchBuiltin(argA, argB);
        break;
      case OP_COMP_INIT: {
        const il = popIdx();
        if (stkKind[il] != VAL_LIST || compSp >= MAX_COMP_FRAMES) {
          pushVal(VAL_ERR, 30, 0.0, 0);
          pc = n;
          break;
        }
        const lid = stkRef[il];
        const f = compSp++;
        cfMode[f] = argA;
        cfListId[f] = lid;
        cfIdx[f] = 0;
        cfLen[f] = listLen[lid];
        cfIterLoc[f] = argB;
        cfAccuLoc[f] = i32(imm);
        cfSteps[f] = 0;
        // Initialize accumulator
        if (argA == COMP_ALL) {
          locKind[cfAccuLoc[f]] = VAL_BOOL;
          locI64[cfAccuLoc[f]] = 1;
        } else if (argA == COMP_EXISTS) {
          locKind[cfAccuLoc[f]] = VAL_BOOL;
          locI64[cfAccuLoc[f]] = 0;
        } else {
          locKind[cfAccuLoc[f]] = VAL_INT;
          locI64[cfAccuLoc[f]] = 0;
        }
        break;
      }
      case OP_COMP_NEXT: {
        const f = compSp - 1;
        if (cfIdx[f] >= cfLen[f] || cfSteps[f] >= 64) {
          pc = i32(imm);
        } else {
          const elemIdx = cfListId[f] * MAX_LIST_LEN + cfIdx[f];
          const iloc = cfIterLoc[f];
          locKind[iloc] = listItemKind[elemIdx];
          locI64[iloc] = listItemI64[elemIdx];
          locF64[iloc] = listItemF64[elemIdx];
          locRef[iloc] = listItemRef[elemIdx];
          cfIdx[f]++;
          cfSteps[f]++;
        }
        break;
      }
      case OP_COMP_STEP: {
        const f = compSp - 1;
        const ir = popIdx();
        const mode = cfMode[f];
        const aloc = cfAccuLoc[f];
        const isTrue = (stkKind[ir] == VAL_BOOL && stkI64[ir] != 0);
        if (mode == COMP_ALL) {
          if (!isTrue) locI64[aloc] = 0;
        } else if (mode == COMP_EXISTS) {
          if (isTrue) locI64[aloc] = 1;
        } else if (mode == COMP_EXISTS_ONE || mode == COMP_COUNT_FILTER) {
          if (isTrue) locI64[aloc] += 1;
        }
        pc = i32(imm);
        break;
      }
      case OP_COMP_END: {
        const f = --compSp;
        const aloc = cfAccuLoc[f];
        if (cfMode[f] == COMP_EXISTS_ONE) {
          pushVal(VAL_BOOL, locI64[aloc] == 1 ? 1 : 0, 0.0, 0);
        } else {
          pushVal(locKind[aloc], locI64[aloc], locF64[aloc], locRef[aloc]);
        }
        break;
      }
      default:
        pushVal(VAL_ERR, 98, 0.0, 0);
        pc = n;
        break;
    }
  }

  if (sp <= 0) return -1;
  const top = sp - 1;
  if (stkKind[top] == VAL_ERR) return -2 - stkI64[top];
  if (stkKind[top] == VAL_BOOL) return stkI64[top];
  if (stkKind[top] == VAL_INT || stkKind[top] == VAL_UINT) return stkI64[top];
  return i64(i32(stkF64[top]));
}
