@external("env", "zinc_run")
export declare function zincRun(codePtr: usize, codeLen: i32): i32;

@external("env", "zinc_get_stat")
export declare function zincGetStat(which: i32): i32;

export const ZOP_HALT: i32 = 0;
export const ZOP_CONST: i32 = 1;
export const ZOP_ACCESS: i32 = 2;
export const ZOP_CLOSURE: i32 = 3;
export const ZOP_CLOSUREREC: i32 = 4;
export const ZOP_OFFSETCLOS: i32 = 5;
export const ZOP_PUSH: i32 = 6;
export const ZOP_POP: i32 = 7;
export const ZOP_APPLY: i32 = 8;
export const ZOP_APPTERM: i32 = 9;
export const ZOP_GRAB: i32 = 10;
export const ZOP_RETURN: i32 = 11;
export const ZOP_PUSHRETADDR: i32 = 12;
export const ZOP_MAKEBLOCK: i32 = 13;
export const ZOP_GETFIELD: i32 = 14;
export const ZOP_BRANCH: i32 = 15;
export const ZOP_BRANCHIF: i32 = 16;
export const ZOP_BRANCHIFNOT: i32 = 17;
export const ZOP_BINOP: i32 = 18;
export const ZOP_TAG_IS: i32 = 19;
export const ZOP_DUP: i32 = 20;
export const ZOP_SWAP_ACCU: i32 = 21;

export const BIN_ADD: i32 = 0;
export const BIN_SUB: i32 = 1;
export const BIN_MUL: i32 = 2;
export const BIN_DIV: i32 = 3;
export const BIN_MOD: i32 = 4;
export const BIN_EQ: i32 = 5;
export const BIN_LT: i32 = 6;
export const BIN_XOR: i32 = 7;

export class ZincChunk {
  buf: StaticArray<i32> = new StaticArray<i32>(1024 * 3);
  len: i32 = 0;

  reset(): void {
    this.len = 0;
  }

  emit(op: i32, a: i32 = 0, b: i32 = 0): i32 {
    const idx = this.len;
    const off = idx * 3;
    this.buf[off + 0] = op;
    this.buf[off + 1] = a;
    this.buf[off + 2] = b;
    this.len = idx + 1;
    return idx;
  }

  patchA(idx: i32, a: i32): void {
    this.buf[idx * 3 + 1] = a;
  }

  patchB(idx: i32, b: i32): void {
    this.buf[idx * 3 + 2] = b;
  }

  ptr(): usize {
    return changetype<usize>(this.buf);
  }
}
