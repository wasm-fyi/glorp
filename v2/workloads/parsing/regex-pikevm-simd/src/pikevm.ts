import { RegexParser } from "./ast";
import {
  ASSERT_END, ASSERT_START, ASSERT_WORD,
  MAX_INSTS, OP_ANY, OP_ASSERT, OP_CHAR, OP_CLASS, OP_JMP, OP_MATCH, OP_SAVE, OP_SPLIT,
  RegexProgram
} from "./compiler";
import { simdFindPrefix } from "./prefilter";

export const MAX_CAPS: i32 = 16; // up to 8 capture groups (16 slots)
export const MAX_THREADS: i32 = 256;

// Thread size = 4 + 16*4 = 68 bytes
const THREAD_STRIDE: i32 = 68;
const CUR_THREADS: usize = memory.data(256 * 68);
const NEXT_THREADS: usize = memory.data(256 * 68);
const VISITED_GEN: usize = memory.data(1024 * 4);
const BEST_CAPS: usize = memory.data(16 * 4);
const TMP_CAPS: usize = memory.data(16 * 4);

@inline
function isWordByte(b: i32): bool {
  return (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || b == 95;
}

@inline
function classMatches(classId: i32, b: u8): bool {
  const ptr = RegexParser.classPtr(classId) + <usize>(b >> 3);
  return (load<u8>(ptr) & (<u8>(1 << (b & 7)))) != 0;
}

export class PikeVM {
  genId: i32 = 1;
  curCount: i32 = 0;
  nextCount: i32 = 0;
  stepsExecuted: u32 = 0;

  resetGen(): void {
    this.genId = 1;
    memory.fill(VISITED_GEN, 0, MAX_INSTS * 4);
  }

  @inline
  nextGen(): i32 {
    this.genId += 1;
    if (this.genId >= 0x70000000) {
      this.resetGen();
    }
    return this.genId;
  }

  checkAssert(kind: i32, hayPtr: usize, hayLen: i32, pos: i32): bool {
    if (kind == ASSERT_START) {
      return pos == 0 || load<u8>(hayPtr + <usize>(pos - 1)) == 10;
    }
    if (kind == ASSERT_END) {
      return pos == hayLen || load<u8>(hayPtr + <usize>pos) == 10;
    }
    if (kind == ASSERT_WORD) {
      const prevW = pos > 0 ? isWordByte(<i32>load<u8>(hayPtr + <usize>(pos - 1))) : false;
      const curW = pos < hayLen ? isWordByte(<i32>load<u8>(hayPtr + <usize>pos)) : false;
      return prevW != curW;
    }
    return false;
  }

  addThread(
    pc: i32,
    capsSrc: usize,
    capSlots: i32,
    hayPtr: usize,
    hayLen: i32,
    pos: i32,
    targetList: usize,
    targetIsNext: bool
  ): void {
    if (pc < 0 || pc >= MAX_INSTS) return;
    const vptr = VISITED_GEN + <usize>(pc * 4);
    if (load<i32>(vptr) == this.genId) return;
    store<i32>(vptr, this.genId);

    const op = RegexProgram.op(pc);
    if (op == OP_JMP) {
      this.addThread(RegexProgram.x(pc), capsSrc, capSlots, hayPtr, hayLen, pos, targetList, targetIsNext);
      return;
    }
    if (op == OP_SPLIT) {
      this.addThread(RegexProgram.x(pc), capsSrc, capSlots, hayPtr, hayLen, pos, targetList, targetIsNext);
      this.addThread(RegexProgram.y(pc), capsSrc, capSlots, hayPtr, hayLen, pos, targetList, targetIsNext);
      return;
    }
    if (op == OP_SAVE) {
      const slot = RegexProgram.x(pc);
      let savedOld: i32 = -1;
      if (slot < capSlots && slot < MAX_CAPS) {
        savedOld = load<i32>(capsSrc + <usize>(slot * 4));
        store<i32>(capsSrc + <usize>(slot * 4), pos);
      }
      this.addThread(pc + 1, capsSrc, capSlots, hayPtr, hayLen, pos, targetList, targetIsNext);
      if (slot < capSlots && slot < MAX_CAPS) {
        store<i32>(capsSrc + <usize>(slot * 4), savedOld);
      }
      return;
    }
    if (op == OP_ASSERT) {
      if (this.checkAssert(RegexProgram.x(pc), hayPtr, hayLen, pos)) {
        this.addThread(pc + 1, capsSrc, capSlots, hayPtr, hayLen, pos, targetList, targetIsNext);
      }
      return;
    }

    const idx = targetIsNext ? this.nextCount : this.curCount;
    if (idx >= MAX_THREADS) return;
    const dst = targetList + <usize>(idx * THREAD_STRIDE);
    store<i32>(dst, pc);
    memory.copy(dst + 4, capsSrc, <usize>(capSlots * 4));
    if (targetIsNext) this.nextCount += 1;
    else this.curCount += 1;
  }

  execAnchoredAt(prog: RegexProgram, hayPtr: usize, hayLen: i32, startPos: i32): bool {
    const slots = prog.captureSlots < MAX_CAPS ? prog.captureSlots : MAX_CAPS;
    for (let i = 0; i < slots; i++) {
      store<i32>(TMP_CAPS + <usize>(i * 4), -1);
      store<i32>(BEST_CAPS + <usize>(i * 4), -1);
    }

    this.curCount = 0;
    this.nextGen();
    this.addThread(0, TMP_CAPS, slots, hayPtr, hayLen, startPos, CUR_THREADS, false);

    let matched = false;
    for (let pos = startPos; pos <= hayLen; pos++) {
      if (this.curCount == 0) break;
      const ch: u8 = pos < hayLen ? load<u8>(hayPtr + <usize>pos) : 0;
      this.nextCount = 0;
      this.nextGen();

      for (let t = 0; t < this.curCount; t++) {
        this.stepsExecuted += 1;
        const thPtr = CUR_THREADS + <usize>(t * THREAD_STRIDE);
        const pc = load<i32>(thPtr);
        const op = RegexProgram.op(pc);

        if (op == OP_MATCH) {
          memory.copy(BEST_CAPS, thPtr + 4, <usize>(slots * 4));
          matched = true;
          break; // leftmost-first priority: drop lower-priority threads
        }
        if (pos == hayLen) continue;

        let stepOk = false;
        if (op == OP_CHAR) {
          stepOk = ch == RegexProgram.argByte(pc);
        } else if (op == OP_ANY) {
          stepOk = ch != 10;
        } else if (op == OP_CLASS) {
          stepOk = classMatches(RegexProgram.x(pc), ch);
        }

        if (stepOk) {
          this.addThread(pc + 1, thPtr + 4, slots, hayPtr, hayLen, pos + 1, NEXT_THREADS, true);
        }
      }

      if (this.nextCount > 0) {
        memory.copy(CUR_THREADS, NEXT_THREADS, <usize>(this.nextCount * THREAD_STRIDE));
      }
      this.curCount = this.nextCount;
    }

    return matched;
  }

  searchAll(prog: RegexProgram, hayPtr: usize, hayLen: i32, outHash: u64): u64 {
    let h = outHash;
    let pos: i32 = 0;
    let matches: u32 = 0;
    const slots = prog.captureSlots < MAX_CAPS ? prog.captureSlots : MAX_CAPS;

    while (pos <= hayLen) {
      if (prog.prefixLen > 0) {
        const hit = simdFindPrefix(hayPtr, hayLen, pos, prog.prefixLen);
        if (hit < 0) break;
        pos = hit;
      }
      if (this.execAnchoredAt(prog, hayPtr, hayLen, pos)) {
        matches += 1;
        const mStart = load<i32>(BEST_CAPS);
        const mEnd = load<i32>(BEST_CAPS + 4);
        // Sign-extend first byte of match to exercise sign-extension
        const firstSigned: i32 = mStart < hayLen ? <i32><i8>load<u8>(hayPtr + <usize>mStart) : -1;
        h = (h ^ <u64>mStart ^ (<u64>mEnd << 16) ^ <u64>firstSigned) * 1099511628211;
        for (let s = 0; s < slots; s++) {
          const val = load<i32>(BEST_CAPS + <usize>(s * 4));
          h = (h ^ <u64>val) * 1099511628211;
        }
        pos = mEnd > pos ? mEnd : pos + 1;
      } else {
        pos += 1;
      }
    }
    return (h ^ <u64>matches) * 1099511628211;
  }
}
