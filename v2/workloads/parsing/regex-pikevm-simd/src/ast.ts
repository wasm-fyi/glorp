// Regex AST arena & recursive-descent parser stored in static linear memory.

export const AST_LIT: u8 = 1;
export const AST_ANY: u8 = 2;
export const AST_CLASS: u8 = 3;
export const AST_CONCAT: u8 = 4;
export const AST_ALT: u8 = 5;
export const AST_REPEAT: u8 = 6;
export const AST_CAPTURE: u8 = 7;
export const AST_ANCHOR_START: u8 = 8;
export const AST_ANCHOR_END: u8 = 9;
export const AST_WORD_BOUND: u8 = 10;
export const AST_EMPTY: u8 = 11;

export const MAX_AST_NODES: i32 = 512;
export const MAX_CHAR_CLASSES: i32 = 64;

// Each AstNode is 16 bytes:
// +0: op (u8)
// +1: greedy (u8)
// +2: litByte (u8)
// +3: pad (u8)
// +4: left / child / classIdx / capSlot (i32)
// +8: right / minRep (i32)
// +12: maxRep (i32)  (-1 = unbounded)
const AST_BUF: usize = memory.data(512 * 16);
const CLASS_BUF: usize = memory.data(64 * 32);

export class RegexParser {
  patPtr: usize = 0;
  patLen: i32 = 0;
  pos: i32 = 0;
  nodeCount: i32 = 0;
  classCount: i32 = 0;
  captureCount: i32 = 0;
  parseErrors: i32 = 0;

  reset(ptr: usize, len: i32): void {
    this.patPtr = ptr;
    this.patLen = len;
    this.pos = 0;
    this.nodeCount = 0;
    this.classCount = 0;
    this.captureCount = 1; // slot 0 is full match
    this.parseErrors = 0;
  }

  @inline
  peek(): i32 {
    if (this.pos >= this.patLen) return -1;
    return <i32>load<u8>(this.patPtr + <usize>this.pos);
  }

  @inline
  next(): i32 {
    if (this.pos >= this.patLen) return -1;
    const c = <i32>load<u8>(this.patPtr + <usize>this.pos);
    this.pos += 1;
    return c;
  }

  allocNode(op: u8, greedy: u8, lit: u8, a: i32, b: i32, c: i32): i32 {
    if (this.nodeCount >= MAX_AST_NODES) {
      this.parseErrors += 1;
      return 0;
    }
    const id = this.nodeCount;
    this.nodeCount += 1;
    const base = AST_BUF + <usize>(id * 16);
    store<u8>(base + 0, op);
    store<u8>(base + 1, greedy);
    store<u8>(base + 2, lit);
    store<u8>(base + 3, 0);
    store<i32>(base + 4, a);
    store<i32>(base + 8, b);
    store<i32>(base + 12, c);
    return id;
  }

  allocClass(): i32 {
    if (this.classCount >= MAX_CHAR_CLASSES) {
      this.parseErrors += 1;
      return 0;
    }
    const id = this.classCount;
    this.classCount += 1;
    const base = CLASS_BUF + <usize>(id * 32);
    memory.fill(base, 0, 32);
    return id;
  }

  @inline
  static nodeOp(id: i32): u8 { return load<u8>(AST_BUF + <usize>(id * 16) + 0); }
  @inline
  static nodeGreedy(id: i32): u8 { return load<u8>(AST_BUF + <usize>(id * 16) + 1); }
  @inline
  static nodeLit(id: i32): u8 { return load<u8>(AST_BUF + <usize>(id * 16) + 2); }
  @inline
  static nodeA(id: i32): i32 { return load<i32>(AST_BUF + <usize>(id * 16) + 4); }
  @inline
  static nodeB(id: i32): i32 { return load<i32>(AST_BUF + <usize>(id * 16) + 8); }
  @inline
  static nodeC(id: i32): i32 { return load<i32>(AST_BUF + <usize>(id * 16) + 12); }

  @inline
  static classPtr(classId: i32): usize {
    return CLASS_BUF + <usize>(classId * 32);
  }

  static setBit(classId: i32, b: i32): void {
    const off = (b >> 3) & 31;
    const mask: i32 = 1 << (b & 7);
    const bit: u8 = <u8>mask;
    const p = RegexParser.classPtr(classId) + <usize>off;
    store<u8>(p, load<u8>(p) | bit);
  }

  static setRange(classId: i32, lo: i32, hi: i32): void {
    const end = hi < 255 ? hi : 255;
    for (let c = lo; c <= end; c++) {
      RegexParser.setBit(classId, c);
    }
  }

  static addDigitClass(classId: i32, invert: bool): void {
    for (let c = 0; c < 256; c++) {
      const isD = c >= 48 && c <= 57;
      if (isD != invert) RegexParser.setBit(classId, c);
    }
  }

  static addWordClass(classId: i32, invert: bool): void {
    for (let c = 0; c < 256; c++) {
      const isW = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
      if (isW != invert) RegexParser.setBit(classId, c);
    }
  }

  static addSpaceClass(classId: i32, invert: bool): void {
    for (let c = 0; c < 256; c++) {
      const isS = c == 32 || c == 9 || c == 10 || c == 13 || c == 11 || c == 12;
      if (isS != invert) RegexParser.setBit(classId, c);
    }
  }

  parse(): i32 {
    return this.parseAlt();
  }

  parseAlt(): i32 {
    let left = this.parseConcat();
    while (this.peek() == 124) { // '|'
      this.next();
      const right = this.parseConcat();
      left = this.allocNode(AST_ALT, 0, 0, left, right, 0);
    }
    return left;
  }

  parseConcat(): i32 {
    let cur = -1;
    while (this.pos < this.patLen) {
      const c = this.peek();
      if (c == 124 || c == 41) break; // '|' or ')'
      const atom = this.parseRepeat();
      if (cur < 0) cur = atom;
      else cur = this.allocNode(AST_CONCAT, 0, 0, cur, atom, 0);
    }
    if (cur < 0) return this.allocNode(AST_EMPTY, 0, 0, 0, 0, 0);
    return cur;
  }

  parseRepeat(): i32 {
    let node = this.parseAtom();
    while (this.pos < this.patLen) {
      const c = this.peek();
      let minRep: i32 = -1;
      let maxRep: i32 = -1;
      if (c == 42) { // '*'
        this.next();
        minRep = 0;
        maxRep = -1;
      } else if (c == 43) { // '+'
        this.next();
        minRep = 1;
        maxRep = -1;
      } else if (c == 63) { // '?'
        this.next();
        minRep = 0;
        maxRep = 1;
      } else if (c == 123) { // '{'
        const saved = this.pos;
        this.next();
        const m = this.parseDecInt();
        if (m >= 0) {
          minRep = m;
          maxRep = m;
          if (this.peek() == 44) { // ','
            this.next();
            if (this.peek() == 125) {
              maxRep = -1;
            } else {
              maxRep = this.parseDecInt();
            }
          }
          if (this.peek() == 125) {
            this.next();
          } else {
            this.pos = saved;
            break;
          }
        } else {
          this.pos = saved;
          break;
        }
      } else {
        break;
      }
      let greedy: u8 = 1;
      if (this.peek() == 63) { // non-greedy '?'
        this.next();
        greedy = 0;
      }
      node = this.allocNode(AST_REPEAT, greedy, 0, node, minRep, maxRep);
    }
    return node;
  }

  parseDecInt(): i32 {
    let any = false;
    let val: i32 = 0;
    while (this.pos < this.patLen) {
      const c = this.peek();
      if (c < 48 || c > 57) break;
      any = true;
      val = val * 10 + (c - 48);
      this.next();
    }
    return any ? val : -1;
  }

  parseAtom(): i32 {
    const c = this.next();
    if (c < 0) return this.allocNode(AST_EMPTY, 0, 0, 0, 0, 0);
    if (c == 46) return this.allocNode(AST_ANY, 0, 0, 0, 0, 0); // '.'
    if (c == 94) return this.allocNode(AST_ANCHOR_START, 0, 0, 0, 0, 0); // '^'
    if (c == 36) return this.allocNode(AST_ANCHOR_END, 0, 0, 0, 0, 0); // '$'
    if (c == 40) { // '('
      let capIdx: i32 = -1;
      if (this.peek() == 63 && this.pos + 1 < this.patLen && load<u8>(this.patPtr + <usize>(this.pos + 1)) == 58) {
        this.pos += 2; // '(?:'
      } else {
        capIdx = this.captureCount;
        this.captureCount += 1;
      }
      const inner = this.parseAlt();
      if (this.peek() == 41) this.next();
      else this.parseErrors += 1;
      if (capIdx >= 0) {
        return this.allocNode(AST_CAPTURE, 0, 0, inner, capIdx, 0);
      }
      return inner;
    }
    if (c == 91) { // '['
      return this.parseCharClass();
    }
    if (c == 92) { // '\'
      return this.parseEscapeAtom();
    }
    return this.allocNode(AST_LIT, 0, <u8>c, 0, 0, 0);
  }

  parseEscapeAtom(): i32 {
    const e = this.next();
    if (e < 0) {
      this.parseErrors += 1;
      return this.allocNode(AST_EMPTY, 0, 0, 0, 0, 0);
    }
    if (e == 98) return this.allocNode(AST_WORD_BOUND, 0, 0, 0, 0, 0); // '\b'
    if (e == 100 || e == 68) {
      const cid = this.allocClass();
      RegexParser.addDigitClass(cid, e == 68);
      return this.allocNode(AST_CLASS, 0, 0, cid, 0, 0);
    }
    if (e == 119 || e == 87) {
      const cid = this.allocClass();
      RegexParser.addWordClass(cid, e == 87);
      return this.allocNode(AST_CLASS, 0, 0, cid, 0, 0);
    }
    if (e == 115 || e == 83) {
      const cid = this.allocClass();
      RegexParser.addSpaceClass(cid, e == 83);
      return this.allocNode(AST_CLASS, 0, 0, cid, 0, 0);
    }
    let ch = e;
    if (e == 110) ch = 10;
    else if (e == 116) ch = 9;
    else if (e == 114) ch = 13;
    return this.allocNode(AST_LIT, 0, <u8>ch, 0, 0, 0);
  }

  parseCharClass(): i32 {
    const cid = this.allocClass();
    let negated = false;
    if (this.peek() == 94) {
      negated = true;
      this.next();
    }
    let first = true;
    while (this.pos < this.patLen) {
      const c = this.next();
      if (c == 93 && !first) break; // ']'
      first = false;
      let startCh = c;
      if (c == 92) {
        const e = this.next();
        if (e == 100) { RegexParser.addDigitClass(cid, false); continue; }
        if (e == 119) { RegexParser.addWordClass(cid, false); continue; }
        if (e == 115) { RegexParser.addSpaceClass(cid, false); continue; }
        startCh = (e == 110) ? 10 : (e == 116 ? 9 : e);
      }
      if (this.peek() == 45 && this.pos + 1 < this.patLen && load<u8>(this.patPtr + <usize>(this.pos + 1)) != 93) {
        this.next(); // '-'
        let endCh = this.next();
        if (endCh == 92) endCh = this.next();
        if (startCh <= endCh) RegexParser.setRange(cid, startCh, endCh);
      } else {
        RegexParser.setBit(cid, startCh);
      }
    }
    if (negated) {
      const p = RegexParser.classPtr(cid);
      for (let i = 0; i < 32; i++) {
        store<u8>(p + <usize>i, load<u8>(p + <usize>i) ^ 0xff);
      }
    }
    return this.allocNode(AST_CLASS, 0, 0, cid, 0, 0);
  }
}
