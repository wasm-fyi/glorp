export const SRC_CAP: i32 = 32768;
export const STRIP_CAP: i32 = 32768;
export const OUT_CAP: i32 = 49152;
export const POOL_CAP: i32 = 32768;
export const MAX_MACROS: i32 = 128;
export const MAX_PARAMS: i32 = 8;
export const MAX_EXTS: i32 = 64;
export const MAX_PRAGMAS: i32 = 64;
export const MAX_IF_STACK: i32 = 32;

export const SRC_PTR: usize = memory.data(SRC_CAP);
export const STRIP_PTR: usize = memory.data(STRIP_CAP);
export const OUT_PTR: usize = memory.data(OUT_CAP);
export const POOL_PTR: usize = memory.data(POOL_CAP);

// Extension table: [nameOff: u32, nameLen: u32, behavior: i32, lineNo: i32] = 16 bytes
export const EXT_PTR: usize = memory.data(MAX_EXTS * 16);

// Pragma table: [textOff: u32, textLen: u32, lineNo: i32, kind: i32] = 16 bytes
export const PRAGMA_PTR: usize = memory.data(MAX_PRAGMAS * 16);

// Macro table: [active: i32, nameOff: u32, nameLen: u32, bodyOff: u32, bodyLen: u32, isFunc: i32, paramCount: i32, pad: i32] = 32 bytes
export const MACRO_PTR: usize = memory.data(MAX_MACROS * 32);
// Macro params: MAX_MACROS * MAX_PARAMS * 8 bytes ([off: u32, len: u32])
export const MACRO_PARAM_PTR: usize = memory.data(MAX_MACROS * MAX_PARAMS * 8);

// Conditional stack: [parentActive: i32, thisMatched: i32, branchTaken: i32, pad: i32] = 16 bytes
export const IF_STACK_PTR: usize = memory.data(MAX_IF_STACK * 16);

// Scratch argument spans for function-like macro expansion: MAX_PARAMS * 8 bytes
export const ARG_SPAN_PTR: usize = memory.data(MAX_PARAMS * 8);
export const EXPAND_TMP_PTR: usize = memory.data(8192);
export const EXPR_TMP_PTR: usize = memory.data(2048);

export class GlslWriter {
  pos: i32 = 0;
  reset(): void {
    this.pos = 0;
  }
  writeAscii(s: string): void {
    const n = s.length;
    for (let i = 0; i < n; i++) {
      if (this.pos < SRC_CAP) {
        store<u8>(SRC_PTR + <usize>this.pos, <u8>s.charCodeAt(i));
        this.pos++;
      }
    }
  }
}

export const gWriter = new GlslWriter();
