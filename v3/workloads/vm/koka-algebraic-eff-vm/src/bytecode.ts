// Koka-style algebraic-effect AST nodes & bytecode definitions
export const EFF_READER: i32 = 1;
export const EFF_STATE: i32 = 2;
export const EFF_YIELD: i32 = 3;
export const EFF_CHOICE: i32 = 4;
export const EFF_ABORT: i32 = 5;
export const EFF_WRITER: i32 = 6;

// Bytecode Opcodes
export const OP_CONST: i32 = 1;
export const OP_LOAD: i32 = 2;
export const OP_STORE: i32 = 3;
export const OP_ADD: i32 = 4;
export const OP_SUB: i32 = 5;
export const OP_MUL: i32 = 6;
export const OP_DIV: i32 = 7;
export const OP_MOD: i32 = 8;
export const OP_XOR: i32 = 9;
export const OP_EQ: i32 = 10;
export const OP_LT: i32 = 11;
export const OP_JMP: i32 = 12;
export const OP_JZ: i32 = 13;
export const OP_POP: i32 = 14;
export const OP_DUP: i32 = 15;
export const OP_PUSH_HANDLER: i32 = 16; // a=effTag, b=initVal, c=catchRel
export const OP_POP_HANDLER: i32 = 17;  // returns final handler state on stack
export const OP_PERFORM: i32 = 18;      // a=effTag, b=opCode (pops arg from stack)
export const OP_CALL_SUB: i32 = 19;     // a=targetPc, b=nargs
export const OP_RET: i32 = 20;
export const OP_HALT: i32 = 21;

export class CodeChunk {
  op: StaticArray<i32> = new StaticArray<i32>(1024);
  a: StaticArray<i32> = new StaticArray<i32>(1024);
  b: StaticArray<i32> = new StaticArray<i32>(1024);
  c: StaticArray<i32> = new StaticArray<i32>(1024);
  len: i32 = 0;

  reset(): void {
    this.len = 0;
  }

  emit(opcode: i32, a: i32 = 0, b: i32 = 0, c: i32 = 0): i32 {
    const idx = this.len;
    this.op[idx] = opcode;
    this.a[idx] = a;
    this.b[idx] = b;
    this.c[idx] = c;
    this.len = idx + 1;
    return idx;
  }

  patchA(idx: i32, val: i32): void {
    this.a[idx] = val;
  }

  patchC(idx: i32, val: i32): void {
    this.c[idx] = val;
  }
}
