import { arenaCalloc } from "./arena";
import {
  IS_CONST,
  IS_CV,
  IS_TMP_VAR,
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
  ZEND_DO_FCALL,
  ZEND_FE_FETCH_R,
  ZEND_FE_RESET_R,
  ZEND_FETCH_DIM_R,
  ZEND_INIT_ARRAY,
  ZEND_INIT_FCALL,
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
  ZendOp,
  ZendOpArray,
} from "./op_array";
import { ZVAL_SIZE, zstrAllocFromAscii, zvalSetLong, zvalSetString } from "./zval";

class OpBuilder {
  oa: ZendOpArray;
  consts: Array<i64> = new Array<i64>();
  constIsStr: Array<bool> = new Array<bool>();
  constStrs: Array<string> = new Array<string>();

  constructor(id: i32, numArgs: i32, lastVar: i32) {
    this.oa = new ZendOpArray();
    this.oa.id = id;
    this.oa.numArgs = numArgs;
    this.oa.lastVar = lastVar;
  }

  cInt(v: i64): i32 {
    const idx = this.consts.length;
    this.consts.push(v);
    this.constIsStr.push(false);
    this.constStrs.push("");
    return idx;
  }

  cStr(s: string): i32 {
    const idx = this.consts.length;
    this.consts.push(0);
    this.constIsStr.push(true);
    this.constStrs.push(s);
    return idx;
  }

  emit(
    opcode: u8,
    op1T: u8,
    op1: i32,
    op2T: u8,
    op2: i32,
    resT: u8,
    res: i32,
    ext: u32 = 0
  ): i32 {
    const op = new ZendOp();
    op.opcode = opcode;
    op.op1Type = op1T;
    op.op1 = op1;
    op.op2Type = op2T;
    op.op2 = op2;
    op.resType = resT;
    op.res = res;
    op.ext = ext;
    const pc = this.oa.ops.length;
    this.oa.ops.push(op);
    return pc;
  }

  finalize(): ZendOpArray {
    const n = this.consts.length;
    this.oa.numConsts = n;
    if (n > 0) {
      const mem = arenaCalloc(<usize>n * ZVAL_SIZE);
      for (let i = 0; i < n; i++) {
        const zv = mem + <usize>i * ZVAL_SIZE;
        if (this.constIsStr[i]) {
          zvalSetString(zv, zstrAllocFromAscii(this.constStrs[i]));
        } else {
          zvalSetLong(zv, this.consts[i]);
        }
      }
      this.oa.constZvals = mem;
    }
    return this.oa;
  }
}

export function buildZendCorpus(seed: i64): Array<ZendOpArray> {
  const table = new Array<ZendOpArray>();

  // Func 0: CoW packed->hash promotion & array_merge workload
  // CVs: $a=0, $b=1, $sum=2, $val=3, $key=4, $merged=5; TMP: T6..T11
  {
    const b = new OpBuilder(0, 0, 12);
    const kHost = b.cStr("host");
    const kPort = b.cStr("port");
    const kMode = b.cStr("mode");
    const vHost = b.cStr("api.internal");
    const vMode = b.cStr("prod");
    const vTag = b.cStr(":v2");
    const cZero = b.cInt(0);
    const cOne = b.cInt(1);
    const cTen = b.cInt(10);
    const c443 = b.cInt(443);
    const c99 = b.cInt(99);
    const cSeed = b.cInt(seed);

    // $a = [10, 443, seed] (packed array)
    b.emit(ZEND_INIT_ARRAY, IS_CONST, cTen, IS_UNUSED, 0, IS_TMP_VAR, 6, 4);
    b.emit(ZEND_ADD_ARRAY_ELEMENT, IS_CONST, c443, IS_UNUSED, 0, IS_TMP_VAR, 6);
    b.emit(ZEND_ADD_ARRAY_ELEMENT, IS_CONST, cSeed, IS_UNUSED, 0, IS_TMP_VAR, 6);
    b.emit(ZEND_ASSIGN, IS_CV, 0, IS_TMP_VAR, 6, IS_UNUSED, 0);

    // $b = $a (CoW shared refcount = 2)
    b.emit(ZEND_ASSIGN, IS_CV, 1, IS_CV, 0, IS_UNUSED, 0);

    // $b[99] = 77 (triggers CoW separation + packed->hash promotion; $a stays packed!)
    const c77 = b.cInt(77);
    b.emit(ZEND_ASSIGN_DIM, IS_CV, 1, IS_CONST, c99, IS_CONST, c77);
    b.emit(ZEND_ASSIGN_DIM, IS_CV, 1, IS_CONST, kHost, IS_CONST, vHost);
    b.emit(ZEND_ASSIGN_DIM, IS_CV, 1, IS_CONST, kPort, IS_CONST, c443);
    b.emit(ZEND_ASSIGN_DIM_OP_ADD, IS_CV, 1, IS_CONST, cOne, IS_CONST, cTen);

    // Build $c in T7: ["mode" => "prod":v2]
    b.emit(ZEND_CONCAT, IS_CONST, vMode, IS_CONST, vTag, IS_TMP_VAR, 8);
    b.emit(ZEND_INIT_ARRAY, IS_TMP_VAR, 8, IS_CONST, kMode, IS_TMP_VAR, 7, 4);
    b.emit(ZEND_ARRAY_MERGE, IS_CV, 1, IS_TMP_VAR, 7, IS_CV, 5);

    // Sum all numeric values in $merged via foreach + add count($a) + strlen(merged["mode"])
    b.emit(ZEND_ASSIGN, IS_CV, 2, IS_CONST, cZero, IS_UNUSED, 0);
    const feResetPc = b.emit(ZEND_FE_RESET_R, IS_CV, 5, IS_UNUSED, 0, IS_UNUSED, 0);
    const feFetchPc = b.emit(ZEND_FE_FETCH_R, IS_UNUSED, 0, IS_CV, 4, IS_CV, 3);
    b.emit(ZEND_ASSIGN_ADD, IS_CV, 2, IS_CV, 3, IS_UNUSED, 0);
    b.emit(ZEND_JMP, IS_UNUSED, feFetchPc, IS_UNUSED, 0, IS_UNUSED, 0);
    const afterFe = b.oa.ops.length;
    b.oa.ops[feResetPc].op2 = afterFe;
    b.oa.ops[feFetchPc].op2 = afterFe;

    // Add untouched $a[1] and count($a) and strlen($merged["mode"])
    b.emit(ZEND_FETCH_DIM_R, IS_CV, 0, IS_CONST, cOne, IS_TMP_VAR, 9);
    b.emit(ZEND_ASSIGN_ADD, IS_CV, 2, IS_TMP_VAR, 9, IS_UNUSED, 0);
    b.emit(ZEND_COUNT, IS_CV, 0, IS_UNUSED, 0, IS_TMP_VAR, 10);
    b.emit(ZEND_ASSIGN_ADD, IS_CV, 2, IS_TMP_VAR, 10, IS_UNUSED, 0);
    b.emit(ZEND_FETCH_DIM_R, IS_CV, 5, IS_CONST, kMode, IS_TMP_VAR, 11);
    b.emit(ZEND_STRLEN, IS_TMP_VAR, 11, IS_UNUSED, 0, IS_TMP_VAR, 10);
    b.emit(ZEND_ASSIGN_ADD, IS_CV, 2, IS_TMP_VAR, 10, IS_UNUSED, 0);
    b.emit(ZEND_RETURN, IS_CV, 2, IS_UNUSED, 0, IS_UNUSED, 0);
    table.push(b.finalize());
  }

  // Func 1: Recursive Zend quicksort over CoW packed array: qsort($arr) -> $sorted
  // CVs: $arr=0, $n=1, $pivot=2, $less=3, $greater=4, $i=5, $cur=6, $res=7; TMP: T8..T11
  {
    const b = new OpBuilder(1, 1, 12);
    const cZero = b.cInt(0);
    const cOne = b.cInt(1);
    const cTwo = b.cInt(2);

    b.emit(ZEND_COUNT, IS_CV, 0, IS_UNUSED, 0, IS_CV, 1);
    b.emit(ZEND_IS_SMALLER, IS_CV, 1, IS_CONST, cTwo, IS_TMP_VAR, 8);
    const jBase = b.emit(ZEND_JMPZ, IS_TMP_VAR, 8, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_RETURN, IS_CV, 0, IS_UNUSED, 0, IS_UNUSED, 0);

    b.oa.ops[jBase].op2 = b.oa.ops.length;
    b.emit(ZEND_FETCH_DIM_R, IS_CV, 0, IS_CONST, cZero, IS_CV, 2); // pivot = $arr[0]
    b.emit(ZEND_INIT_ARRAY, IS_UNUSED, 0, IS_UNUSED, 0, IS_CV, 3, 8); // $less = []
    b.emit(ZEND_INIT_ARRAY, IS_UNUSED, 0, IS_UNUSED, 0, IS_CV, 4, 8); // $greater = []
    b.emit(ZEND_ASSIGN, IS_CV, 5, IS_CONST, cOne, IS_UNUSED, 0);     // $i = 1

    const loopHead = b.oa.ops.length;
    b.emit(ZEND_IS_SMALLER, IS_CV, 5, IS_CV, 1, IS_TMP_VAR, 8);
    const loopExit = b.emit(ZEND_JMPZ, IS_TMP_VAR, 8, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_FETCH_DIM_R, IS_CV, 0, IS_CV, 5, IS_CV, 6);
    b.emit(ZEND_IS_SMALLER_OR_EQUAL, IS_CV, 6, IS_CV, 2, IS_TMP_VAR, 9);
    const elseBranch = b.emit(ZEND_JMPZ, IS_TMP_VAR, 9, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_ASSIGN_DIM, IS_CV, 3, IS_UNUSED, 0, IS_CV, 6);
    const afterIf = b.emit(ZEND_JMP, IS_UNUSED, 0, IS_UNUSED, 0, IS_UNUSED, 0);
    b.oa.ops[elseBranch].op2 = b.oa.ops.length;
    b.emit(ZEND_ASSIGN_DIM, IS_CV, 4, IS_UNUSED, 0, IS_CV, 6);
    b.oa.ops[afterIf].op1 = b.oa.ops.length;
    b.emit(ZEND_ASSIGN_ADD, IS_CV, 5, IS_CONST, cOne, IS_UNUSED, 0);
    b.emit(ZEND_JMP, IS_UNUSED, loopHead, IS_UNUSED, 0, IS_UNUSED, 0);

    b.oa.ops[loopExit].op2 = b.oa.ops.length;
    // Recurse on $less and $greater
    b.emit(ZEND_INIT_FCALL, IS_UNUSED, 1, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_SEND_VAL, IS_CV, 3, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_DO_FCALL, IS_UNUSED, 0, IS_UNUSED, 0, IS_TMP_VAR, 8);

    b.emit(ZEND_INIT_FCALL, IS_UNUSED, 1, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_SEND_VAL, IS_CV, 4, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_DO_FCALL, IS_UNUSED, 0, IS_UNUSED, 0, IS_TMP_VAR, 9);

    b.emit(ZEND_ASSIGN_DIM, IS_TMP_VAR, 8, IS_UNUSED, 0, IS_CV, 2); // append pivot
    b.emit(ZEND_ARRAY_MERGE, IS_TMP_VAR, 8, IS_TMP_VAR, 9, IS_CV, 7);
    b.emit(ZEND_RETURN, IS_CV, 7, IS_UNUSED, 0, IS_UNUSED, 0);
    table.push(b.finalize());
  }

  // Func 2: Driver building 40-element pseudo-random packed array, invoking qsort, hashing sorted output
  // CVs: $arr=0, $i=1, $x=2, $sorted=3, $acc=4, $v=5; TMP: T6..T9
  {
    const b = new OpBuilder(2, 0, 10);
    const cZero = b.cInt(0);
    const cOne = b.cInt(1);
    const c40 = b.cInt(40);
    const cMul = b.cInt(1664525);
    const cAdd = b.cInt(1013904223);
    const cMod = b.cInt(10007);
    const cSeed = b.cInt(seed * 37 + 19);
    const c31 = b.cInt(31);

    b.emit(ZEND_INIT_ARRAY, IS_UNUSED, 0, IS_UNUSED, 0, IS_CV, 0, 16);
    b.emit(ZEND_ASSIGN, IS_CV, 1, IS_CONST, cZero, IS_UNUSED, 0);
    b.emit(ZEND_ASSIGN, IS_CV, 2, IS_CONST, cSeed, IS_UNUSED, 0);

    const genHead = b.oa.ops.length;
    b.emit(ZEND_IS_SMALLER, IS_CV, 1, IS_CONST, c40, IS_TMP_VAR, 6);
    const genExit = b.emit(ZEND_JMPZ, IS_TMP_VAR, 6, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_MUL, IS_CV, 2, IS_CONST, cMul, IS_TMP_VAR, 7);
    b.emit(ZEND_ADD, IS_TMP_VAR, 7, IS_CONST, cAdd, IS_TMP_VAR, 8);
    b.emit(ZEND_MOD, IS_TMP_VAR, 8, IS_CONST, cMod, IS_CV, 2);
    b.emit(ZEND_ASSIGN_DIM, IS_CV, 0, IS_UNUSED, 0, IS_CV, 2);
    b.emit(ZEND_ASSIGN_ADD, IS_CV, 1, IS_CONST, cOne, IS_UNUSED, 0);
    b.emit(ZEND_JMP, IS_UNUSED, genHead, IS_UNUSED, 0, IS_UNUSED, 0);

    b.oa.ops[genExit].op2 = b.oa.ops.length;
    b.emit(ZEND_INIT_FCALL, IS_UNUSED, 1, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_SEND_VAL, IS_CV, 0, IS_UNUSED, 0, IS_UNUSED, 0);
    b.emit(ZEND_DO_FCALL, IS_UNUSED, 0, IS_UNUSED, 0, IS_CV, 3);

    b.emit(ZEND_ASSIGN, IS_CV, 4, IS_CONST, cZero, IS_UNUSED, 0);
    const feR = b.emit(ZEND_FE_RESET_R, IS_CV, 3, IS_UNUSED, 0, IS_UNUSED, 0);
    const feF = b.emit(ZEND_FE_FETCH_R, IS_UNUSED, 0, IS_CV, 1, IS_CV, 5);
    b.emit(ZEND_MUL, IS_CV, 4, IS_CONST, c31, IS_TMP_VAR, 7);
    b.emit(ZEND_ADD, IS_TMP_VAR, 7, IS_CV, 5, IS_TMP_VAR, 8);
    b.emit(ZEND_ADD, IS_TMP_VAR, 8, IS_CV, 1, IS_CV, 4);
    b.emit(ZEND_JMP, IS_UNUSED, feF, IS_UNUSED, 0, IS_UNUSED, 0);
    const feEnd = b.oa.ops.length;
    b.oa.ops[feR].op2 = feEnd;
    b.oa.ops[feF].op2 = feEnd;

    // Also verify $arr[0] remained unsorted (CoW preserved original)
    b.emit(ZEND_FETCH_DIM_R, IS_CV, 0, IS_CONST, cZero, IS_TMP_VAR, 9);
    b.emit(ZEND_SUB, IS_CV, 4, IS_TMP_VAR, 9, IS_CV, 4);
    b.emit(ZEND_RETURN, IS_CV, 4, IS_UNUSED, 0, IS_UNUSED, 0);
    table.push(b.finalize());
  }

  return table;
}
