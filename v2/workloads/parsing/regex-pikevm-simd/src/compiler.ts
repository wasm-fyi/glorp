import {
  AST_ALT, AST_ANCHOR_END, AST_ANCHOR_START, AST_ANY, AST_CAPTURE,
  AST_CLASS, AST_CONCAT, AST_EMPTY, AST_LIT, AST_REPEAT, AST_WORD_BOUND,
  RegexParser
} from "./ast";

export const OP_CHAR: u8 = 1;
export const OP_ANY: u8 = 2;
export const OP_CLASS: u8 = 3;
export const OP_SPLIT: u8 = 4;
export const OP_JMP: u8 = 5;
export const OP_SAVE: u8 = 6;
export const OP_ASSERT: u8 = 7;
export const OP_MATCH: u8 = 8;

export const ASSERT_START: i32 = 1;
export const ASSERT_END: i32 = 2;
export const ASSERT_WORD: i32 = 3;

export const MAX_INSTS: i32 = 1024;
export const MAX_PREFIX: i32 = 32;

// Instruction layout (12 bytes):
// +0: op (u8)
// +1: argByte (u8)
// +2: pad (u16)
// +4: x (i32)
// +8: y (i32)
export const INST_BUF: usize = memory.data(1024 * 12);
export const PREFIX_BUF: usize = memory.data(32);

export class RegexProgram {
  instCount: i32 = 0;
  captureSlots: i32 = 2;
  prefixLen: i32 = 0;
  hasStartAnchor: bool = false;

  reset(): void {
    this.instCount = 0;
    this.captureSlots = 2;
    this.prefixLen = 0;
    this.hasStartAnchor = false;
  }

  emit(op: u8, argByte: u8, x: i32, y: i32): i32 {
    if (this.instCount >= MAX_INSTS) return MAX_INSTS - 1;
    const pc = this.instCount;
    this.instCount += 1;
    const base = INST_BUF + <usize>(pc * 12);
    store<u8>(base + 0, op);
    store<u8>(base + 1, argByte);
    store<u16>(base + 2, 0);
    store<i32>(base + 4, x);
    store<i32>(base + 8, y);
    return pc;
  }

  @inline
  patchX(pc: i32, x: i32): void {
    store<i32>(INST_BUF + <usize>(pc * 12) + 4, x);
  }

  @inline
  patchY(pc: i32, y: i32): void {
    store<i32>(INST_BUF + <usize>(pc * 12) + 8, y);
  }

  @inline
  static op(pc: i32): u8 { return load<u8>(INST_BUF + <usize>(pc * 12) + 0); }
  @inline
  static argByte(pc: i32): u8 { return load<u8>(INST_BUF + <usize>(pc * 12) + 1); }
  @inline
  static x(pc: i32): i32 { return load<i32>(INST_BUF + <usize>(pc * 12) + 4); }
  @inline
  static y(pc: i32): i32 { return load<i32>(INST_BUF + <usize>(pc * 12) + 8); }

  compile(rootAst: i32, captureCount: i32): void {
    this.reset();
    this.captureSlots = captureCount * 2;
    this.extractPrefix(rootAst);
    // Wrap pattern in implicit capture slot 0..1
    this.emit(OP_SAVE, 0, 0, 0);
    this.compileNode(rootAst);
    this.emit(OP_SAVE, 0, 1, 0);
    this.emit(OP_MATCH, 0, 0, 0);
  }

  extractPrefix(id: i32): bool {
    const op = RegexParser.nodeOp(id);
    if (op == AST_LIT) {
      if (this.prefixLen < MAX_PREFIX) {
        store<u8>(PREFIX_BUF + <usize>this.prefixLen, RegexParser.nodeLit(id));
        this.prefixLen += 1;
      }
      return true;
    }
    if (op == AST_ANCHOR_START) {
      if (this.prefixLen == 0) this.hasStartAnchor = true;
      return true;
    }
    if (op == AST_CAPTURE) {
      return this.extractPrefix(RegexParser.nodeA(id));
    }
    if (op == AST_CONCAT) {
      if (!this.extractPrefix(RegexParser.nodeA(id))) return false;
      return this.extractPrefix(RegexParser.nodeB(id));
    }
    if (op == AST_REPEAT) {
      const minR = RegexParser.nodeB(id);
      if (minR >= 1) {
        const child = RegexParser.nodeA(id);
        if (RegexParser.nodeOp(child) == AST_LIT) {
          for (let i = 0; i < minR && this.prefixLen < MAX_PREFIX; i++) {
            store<u8>(PREFIX_BUF + <usize>this.prefixLen, RegexParser.nodeLit(child));
            this.prefixLen += 1;
          }
          return RegexParser.nodeC(id) == minR;
        }
      }
      return false;
    }
    return false;
  }

  compileNode(id: i32): void {
    const op = RegexParser.nodeOp(id);
    if (op == AST_EMPTY) return;
    if (op == AST_LIT) {
      this.emit(OP_CHAR, RegexParser.nodeLit(id), 0, 0);
      return;
    }
    if (op == AST_ANY) {
      this.emit(OP_ANY, 0, 0, 0);
      return;
    }
    if (op == AST_CLASS) {
      this.emit(OP_CLASS, 0, RegexParser.nodeA(id), 0);
      return;
    }
    if (op == AST_ANCHOR_START) {
      this.emit(OP_ASSERT, 0, ASSERT_START, 0);
      return;
    }
    if (op == AST_ANCHOR_END) {
      this.emit(OP_ASSERT, 0, ASSERT_END, 0);
      return;
    }
    if (op == AST_WORD_BOUND) {
      this.emit(OP_ASSERT, 0, ASSERT_WORD, 0);
      return;
    }
    if (op == AST_CONCAT) {
      this.compileNode(RegexParser.nodeA(id));
      this.compileNode(RegexParser.nodeB(id));
      return;
    }
    if (op == AST_CAPTURE) {
      const cap = RegexParser.nodeB(id);
      this.emit(OP_SAVE, 0, cap * 2, 0);
      this.compileNode(RegexParser.nodeA(id));
      this.emit(OP_SAVE, 0, cap * 2 + 1, 0);
      return;
    }
    if (op == AST_ALT) {
      const splitPc = this.emit(OP_SPLIT, 0, 0, 0);
      const l1 = this.instCount;
      this.compileNode(RegexParser.nodeA(id));
      const jmpPc = this.emit(OP_JMP, 0, 0, 0);
      const l2 = this.instCount;
      this.compileNode(RegexParser.nodeB(id));
      const after = this.instCount;
      this.patchX(splitPc, l1);
      this.patchY(splitPc, l2);
      this.patchX(jmpPc, after);
      return;
    }
    if (op == AST_REPEAT) {
      const child = RegexParser.nodeA(id);
      const minR = RegexParser.nodeB(id);
      const maxR = RegexParser.nodeC(id);
      const greedy = RegexParser.nodeGreedy(id) != 0;

      for (let i = 0; i < minR; i++) {
        this.compileNode(child);
      }
      if (maxR < 0) {
        // Unbounded tail (*)
        const loopHead = this.instCount;
        const splitPc = this.emit(OP_SPLIT, 0, 0, 0);
        const bodyPc = this.instCount;
        this.compileNode(child);
        this.emit(OP_JMP, 0, loopHead, 0);
        const outPc = this.instCount;
        if (greedy) {
          this.patchX(splitPc, bodyPc);
          this.patchY(splitPc, outPc);
        } else {
          this.patchX(splitPc, outPc);
          this.patchY(splitPc, bodyPc);
        }
      } else {
        // Bounded optional repetitions up to (maxR - minR)
        const extra = maxR - minR;
        for (let i = 0; i < extra; i++) {
          const splitPc = this.emit(OP_SPLIT, 0, 0, 0);
          const bodyPc = this.instCount;
          this.compileNode(child);
          const outPc = this.instCount;
          if (greedy) {
            this.patchX(splitPc, bodyPc);
            this.patchY(splitPc, outPc);
          } else {
            this.patchX(splitPc, outPc);
            this.patchY(splitPc, bodyPc);
          }
        }
      }
    }
  }
}
