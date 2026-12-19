export const IS_UNUSED: u8 = 0;
export const IS_CONST: u8 = 1;
export const IS_TMP_VAR: u8 = 2;
export const IS_VAR: u8 = 3;
export const IS_CV: u8 = 4;

export const ZEND_NOP: u8 = 0;
export const ZEND_ASSIGN: u8 = 1;
export const ZEND_ASSIGN_ADD: u8 = 2;
export const ZEND_ADD: u8 = 3;
export const ZEND_SUB: u8 = 4;
export const ZEND_MUL: u8 = 5;
export const ZEND_DIV: u8 = 6;
export const ZEND_MOD: u8 = 7;
export const ZEND_CONCAT: u8 = 8;
export const ZEND_IS_EQUAL: u8 = 9;
export const ZEND_IS_IDENTICAL: u8 = 10;
export const ZEND_IS_SMALLER: u8 = 11;
export const ZEND_IS_SMALLER_OR_EQUAL: u8 = 12;
export const ZEND_JMP: u8 = 13;
export const ZEND_JMPZ: u8 = 14;
export const ZEND_JMPNZ: u8 = 15;
export const ZEND_INIT_ARRAY: u8 = 16;
export const ZEND_ADD_ARRAY_ELEMENT: u8 = 17;
export const ZEND_FETCH_DIM_R: u8 = 18;
export const ZEND_ASSIGN_DIM: u8 = 19;
export const ZEND_ASSIGN_DIM_OP_ADD: u8 = 20;
export const ZEND_FE_RESET_R: u8 = 21;
export const ZEND_FE_FETCH_R: u8 = 22;
export const ZEND_INIT_FCALL: u8 = 23;
export const ZEND_SEND_VAL: u8 = 24;
export const ZEND_DO_FCALL: u8 = 25;
export const ZEND_RETURN: u8 = 26;
export const ZEND_COUNT: u8 = 27;
export const ZEND_STRLEN: u8 = 28;
export const ZEND_ARRAY_MERGE: u8 = 29;

export class ZendOp {
  opcode: u8 = 0;
  op1Type: u8 = 0;
  op2Type: u8 = 0;
  resType: u8 = 0;
  op1: i32 = 0;
  op2: i32 = 0;
  res: i32 = 0;
  ext: u32 = 0;
}

export class ZendOpArray {
  id: i32 = 0;
  numArgs: i32 = 0;
  lastVar: i32 = 0; // number of CV + TMP slots
  ops: Array<ZendOp> = new Array<ZendOp>();
  constZvals: usize = 0; // pointer to arena-allocated const Zval array
  numConsts: i32 = 0;
}
