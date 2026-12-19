// OpenType CFF Type-2 CharString Stack Virtual Machine

import {
  addHStem,
  addVStem,
  applyHintMaskBytes,
  getMaskByteCount,
  hintsReset
} from "./hints";
import {
  getCurRawX,
  getCurRawY,
  getHasWidth,
  pathCloseContour,
  pathCurveTo,
  pathLineTo,
  pathMoveTo,
  pathReset,
  setGlyphWidth
} from "./flatten";

const MAX_STACK: i32 = 48;
const MAX_TRANSIENT: i32 = 32;
const MAX_CALL_DEPTH: i32 = 10;

// Stack stored as 16.16 fixed point (i32) or f32? Using f32 gives exact IEEE-754 parity across V8/Wasmtime
// for div/sqrt/mul while 16.16 numbers convert cleanly by dividing by 65536.0.
const STACK: usize = memory.data(MAX_STACK * 4);
const TRANSIENT: usize = memory.data(MAX_TRANSIENT * 4);
// Call stack frames: returnPc (u32), subrPtr (usize), subrLen (i32), padding (i32) = 16 bytes
const CALL_STACK: usize = memory.data(MAX_CALL_DEPTH * 16);

// Subroutine index tables: ptr (usize), len (i32), pad (i32) = 16 bytes per entry
export const MAX_SUBRS: i32 = 64;
const LOCAL_SUBRS: usize = memory.data(MAX_SUBRS * 16);
const GLOBAL_SUBRS: usize = memory.data(MAX_SUBRS * 16);

let localSubrCount: i32 = 0;
let globalSubrCount: i32 = 0;
let localSubrBias: i32 = 107;
let globalSubrBias: i32 = 107;

let sp: i32 = 0;
let callSp: i32 = 0;
let widthCleared: bool = false;

export function vmRegisterLocalSubrs(count: i32): void {
  localSubrCount = count;
  localSubrBias = count < 1240 ? 107 : (count < 33900 ? 1131 : 32768);
}

export function vmSetLocalSubr(idx: i32, ptr: usize, len: i32): void {
  if (idx < 0 || idx >= MAX_SUBRS) return;
  const off = <usize>idx * 16;
  store<usize>(LOCAL_SUBRS + off, ptr);
  store<i32>(LOCAL_SUBRS + off + 8, len);
}

export function vmRegisterGlobalSubrs(count: i32): void {
  globalSubrCount = count;
  globalSubrBias = count < 1240 ? 107 : (count < 33900 ? 1131 : 32768);
}

export function vmSetGlobalSubr(idx: i32, ptr: usize, len: i32): void {
  if (idx < 0 || idx >= MAX_SUBRS) return;
  const off = <usize>idx * 16;
  store<usize>(GLOBAL_SUBRS + off, ptr);
  store<i32>(GLOBAL_SUBRS + off + 8, len);
}

@inline
function push(v: f32): void {
  if (sp < MAX_STACK) {
    store<f32>(STACK + <usize>sp * 4, v);
    sp++;
  }
}

@inline
function pop(): f32 {
  if (sp > 0) {
    sp--;
    return load<f32>(STACK + <usize>sp * 4);
  }
  return 0.0;
}

@inline
function getArg(idx: i32): f32 {
  return load<f32>(STACK + <usize>idx * 4);
}

@inline
function clearStack(): void {
  sp = 0;
  widthCleared = true;
}

function consumeOptionalWidth(expectedParity: i32): i32 {
  let start: i32 = 0;
  if (!widthCleared && !getHasWidth()) {
    if ((sp & 1) !== expectedParity) {
      setGlyphWidth(500.0 + getArg(0));
      start = 1;
    }
    widthCleared = true;
  }
  return start;
}

function execStems(isHStem: bool): void {
  const start = consumeOptionalWidth(0);
  let acc: f32 = 0.0;
  let i = start;
  while (i + 1 < sp) {
    const e0 = acc + getArg(i);
    const e1 = e0 + getArg(i + 1);
    acc = e1;
    if (isHStem) {
      addHStem(e0, e1);
    } else {
      addVStem(e0, e1);
    }
    i += 2;
  }
  clearStack();
}

export function vmExecuteCharString(
  codePtr: usize,
  codeLen: i32,
  scale: f32,
  useHints: bool,
  defaultWidth: f32
): i32 {
  hintsReset(scale);
  pathReset(useHints, defaultWidth);
  sp = 0;
  callSp = 0;
  widthCleared = false;
  for (let i: i32 = 0; i < MAX_TRANSIENT; i++) {
    store<f32>(TRANSIENT + <usize>i * 4, 0.0);
  }

  let curPtr = codePtr;
  let curLen = codeLen;
  let pc: i32 = 0;
  let opsExecuted: i32 = 0;

  while (pc < curLen && opsExecuted < 65536) {
    const b0 = <i32>load<u8>(curPtr + <usize>pc);
    pc++;

    // Number encoding (CFF Type-2 §3.2)
    if (b0 === 28) {
      const hi = <i32>load<u8>(curPtr + <usize>pc);
      const lo = <i32>load<u8>(curPtr + <usize>pc + 1);
      pc += 2;
      let val = (hi << 8) | lo;
      if ((val & 0x8000) !== 0) val |= ~0xFFFF;
      push(<f32>val);
      continue;
    }
    if (b0 >= 32 && b0 <= 246) {
      push(<f32>(b0 - 139));
      continue;
    }
    if (b0 >= 247 && b0 <= 250) {
      const b1 = <i32>load<u8>(curPtr + <usize>pc);
      pc++;
      push(<f32>((b0 - 247) * 256 + b1 + 108));
      continue;
    }
    if (b0 >= 251 && b0 <= 254) {
      const b1 = <i32>load<u8>(curPtr + <usize>pc);
      pc++;
      push(<f32>(-(b0 - 251) * 256 - b1 - 108));
      continue;
    }
    if (b0 === 255) {
      const v0 = <u32>load<u8>(curPtr + <usize>pc);
      const v1 = <u32>load<u8>(curPtr + <usize>pc + 1);
      const v2 = <u32>load<u8>(curPtr + <usize>pc + 2);
      const v3 = <u32>load<u8>(curPtr + <usize>pc + 3);
      pc += 4;
      const raw: i32 = <i32>((v0 << 24) | (v1 << 16) | (v2 << 8) | v3);
      push(<f32>raw / 65536.0);
      continue;
    }

    opsExecuted++;

    // Operators
    if (b0 === 1 || b0 === 18) {
      // hstem / hstemhm
      execStems(true);
    } else if (b0 === 3 || b0 === 23) {
      // vstem / vstemhm
      execStems(false);
    } else if (b0 === 19 || b0 === 20) {
      // hintmask / cntrmask
      if (sp > 0) {
        execStems(false);
      }
      const maskBytes = getMaskByteCount();
      if (b0 === 19 && pc + maskBytes <= curLen) {
        applyHintMaskBytes(curPtr + <usize>pc, maskBytes);
      }
      pc += maskBytes;
      clearStack();
    } else if (b0 === 4) {
      // vmoveto
      const start = consumeOptionalWidth(1);
      if (start < sp) pathMoveTo(0.0, getArg(start));
      clearStack();
    } else if (b0 === 22) {
      // hmoveto
      const start = consumeOptionalWidth(1);
      if (start < sp) pathMoveTo(getArg(start), 0.0);
      clearStack();
    } else if (b0 === 21) {
      // rmoveto
      const start = consumeOptionalWidth(0);
      if (start + 1 < sp) pathMoveTo(getArg(start), getArg(start + 1));
      clearStack();
    } else if (b0 === 5) {
      // rlineto
      let i: i32 = 0;
      while (i + 1 < sp) {
        pathLineTo(getArg(i), getArg(i + 1));
        i += 2;
      }
      clearStack();
    } else if (b0 === 6) {
      // hlineto
      let horiz = true;
      for (let i: i32 = 0; i < sp; i++) {
        if (horiz) pathLineTo(getArg(i), 0.0);
        else pathLineTo(0.0, getArg(i));
        horiz = !horiz;
      }
      clearStack();
    } else if (b0 === 7) {
      // vlineto
      let horiz = false;
      for (let i: i32 = 0; i < sp; i++) {
        if (horiz) pathLineTo(getArg(i), 0.0);
        else pathLineTo(0.0, getArg(i));
        horiz = !horiz;
      }
      clearStack();
    } else if (b0 === 8) {
      // rrcurveto
      let i: i32 = 0;
      while (i + 5 < sp) {
        pathCurveTo(getArg(i), getArg(i + 1), getArg(i + 2), getArg(i + 3), getArg(i + 4), getArg(i + 5));
        i += 6;
      }
      clearStack();
    } else if (b0 === 24) {
      // rcurveline
      let i: i32 = 0;
      while (i + 7 < sp) {
        pathCurveTo(getArg(i), getArg(i + 1), getArg(i + 2), getArg(i + 3), getArg(i + 4), getArg(i + 5));
        i += 6;
      }
      if (i + 1 < sp) {
        pathLineTo(getArg(i), getArg(i + 1));
      }
      clearStack();
    } else if (b0 === 25) {
      // rlinecurve
      let i: i32 = 0;
      while (i + 7 < sp) {
        pathLineTo(getArg(i), getArg(i + 1));
        i += 2;
      }
      if (i + 5 < sp) {
        pathCurveTo(getArg(i), getArg(i + 1), getArg(i + 2), getArg(i + 3), getArg(i + 4), getArg(i + 5));
      }
      clearStack();
    } else if (b0 === 26) {
      // vvcurveto
      let i: i32 = 0;
      let dx1: f32 = 0.0;
      if ((sp & 3) === 1 && sp > 0) {
        dx1 = getArg(0);
        i = 1;
      }
      while (i + 3 < sp) {
        pathCurveTo(dx1, getArg(i), getArg(i + 1), getArg(i + 2), 0.0, getArg(i + 3));
        dx1 = 0.0;
        i += 4;
      }
      clearStack();
    } else if (b0 === 27) {
      // hhcurveto
      let i: i32 = 0;
      let dy1: f32 = 0.0;
      if ((sp & 3) === 1 && sp > 0) {
        dy1 = getArg(0);
        i = 1;
      }
      while (i + 3 < sp) {
        pathCurveTo(getArg(i), dy1, getArg(i + 1), getArg(i + 2), getArg(i + 3), 0.0);
        dy1 = 0.0;
        i += 4;
      }
      clearStack();
    } else if (b0 === 30 || b0 === 31) {
      // vhcurveto (30) / hvcurveto (31)
      let horiz = (b0 === 31);
      let i: i32 = 0;
      while (i + 3 < sp) {
        const isLast = (i + 5 === sp);
        const extra = isLast ? getArg(i + 4) : <f32>0.0;
        if (horiz) {
          pathCurveTo(getArg(i), 0.0, getArg(i + 1), getArg(i + 2), extra, getArg(i + 3));
        } else {
          pathCurveTo(0.0, getArg(i), getArg(i + 1), getArg(i + 2), getArg(i + 3), extra);
        }
        horiz = !horiz;
        i += isLast ? 5 : 4;
      }
      clearStack();
    } else if (b0 === 10 || b0 === 29) {
      // callsubr (10) / callgsubr (29)
      const isGlobal = (b0 === 29);
      const subrIdx = <i32>pop() + (isGlobal ? globalSubrBias : localSubrBias);
      const maxS = isGlobal ? globalSubrCount : localSubrCount;
      if (subrIdx >= 0 && subrIdx < maxS && callSp < MAX_CALL_DEPTH) {
        const fOff = <usize>callSp * 16;
        store<u32>(CALL_STACK + fOff, <u32>pc);
        store<usize>(CALL_STACK + fOff + 4, curPtr);
        store<i32>(CALL_STACK + fOff + 12, curLen);
        callSp++;

        const sTable = isGlobal ? GLOBAL_SUBRS : LOCAL_SUBRS;
        const sOff = <usize>subrIdx * 16;
        curPtr = load<usize>(sTable + sOff);
        curLen = load<i32>(sTable + sOff + 8);
        pc = 0;
      }
    } else if (b0 === 11) {
      // return
      if (callSp > 0) {
        callSp--;
        const fOff = <usize>callSp * 16;
        pc = <i32>load<u32>(CALL_STACK + fOff);
        curPtr = load<usize>(CALL_STACK + fOff + 4);
        curLen = load<i32>(CALL_STACK + fOff + 12);
      } else {
        break;
      }
    } else if (b0 === 14) {
      // endchar
      consumeOptionalWidth(0);
      pathCloseContour();
      clearStack();
      break;
    } else if (b0 === 12) {
      // Escape 2-byte operators
      if (pc >= curLen) break;
      const b1 = <i32>load<u8>(curPtr + <usize>pc);
      pc++;
      if (b1 === 0) {
        // dotsection
      } else if (b1 === 3) {
        // and
        const b = pop() !== 0.0;
        const a = pop() !== 0.0;
        push((a && b) ? 1.0 : 0.0);
      } else if (b1 === 4) {
        // or
        const b = pop() !== 0.0;
        const a = pop() !== 0.0;
        push((a || b) ? 1.0 : 0.0);
      } else if (b1 === 5) {
        // not
        push(pop() === 0.0 ? 1.0 : 0.0);
      } else if (b1 === 9) {
        // abs
        push(Mathf.abs(pop()));
      } else if (b1 === 10) {
        // add
        const b = pop();
        push(pop() + b);
      } else if (b1 === 11) {
        // sub
        const b = pop();
        push(pop() - b);
      } else if (b1 === 12) {
        // div
        const b = pop();
        const a = pop();
        push(b !== 0.0 ? a / b : 0.0);
      } else if (b1 === 14) {
        // neg
        push(-pop());
      } else if (b1 === 15) {
        // eq
        const b = pop();
        push(pop() === b ? 1.0 : 0.0);
      } else if (b1 === 18) {
        // drop
        pop();
      } else if (b1 === 20) {
        // put: val i -> transient[i] = val
        const idx = <i32>pop();
        const val = pop();
        if (idx >= 0 && idx < MAX_TRANSIENT) {
          store<f32>(TRANSIENT + <usize>idx * 4, val);
        }
      } else if (b1 === 21) {
        // get: i -> transient[i]
        const idx = <i32>pop();
        if (idx >= 0 && idx < MAX_TRANSIENT) {
          push(load<f32>(TRANSIENT + <usize>idx * 4));
        } else {
          push(0.0);
        }
      } else if (b1 === 22) {
        // ifelse: s1 s2 v1 v2 -> (v1 <= v2 ? s1 : s2)
        const v2 = pop();
        const v1 = pop();
        const s2 = pop();
        const s1 = pop();
        push(v1 <= v2 ? s1 : s2);
      } else if (b1 === 24) {
        // mul
        const b = pop();
        push(pop() * b);
      } else if (b1 === 26) {
        // sqrt
        const a = pop();
        push(a > 0.0 ? Mathf.sqrt(a) : 0.0);
      } else if (b1 === 27) {
        // dup
        if (sp > 0) push(getArg(sp - 1));
      } else if (b1 === 28) {
        // exch
        if (sp >= 2) {
          const a = getArg(sp - 2);
          const b = getArg(sp - 1);
          store<f32>(STACK + <usize>(sp - 2) * 4, b);
          store<f32>(STACK + <usize>(sp - 1) * 4, a);
        }
      } else if (b1 === 29) {
        // index
        let idx = <i32>pop();
        if (idx < 0) idx = 0;
        if (idx < sp) push(getArg(sp - 1 - idx));
        else if (sp > 0) push(getArg(0));
      } else if (b1 === 30) {
        // roll: num j
        let j = <i32>pop();
        const n = <i32>pop();
        if (n > 1 && n <= sp) {
          j = ((j % n) + n) % n;
          const base = sp - n;
          for (let step: i32 = 0; step < j; step++) {
            const top = getArg(sp - 1);
            for (let k: i32 = sp - 1; k > base; k--) {
              store<f32>(STACK + <usize>k * 4, getArg(k - 1));
            }
            store<f32>(STACK + <usize>base * 4, top);
          }
        }
      } else if (b1 === 34) {
        // hflex: dx1 dx2 dy2 dx3 dx4 dx5 dx6 (7 args)
        if (sp >= 7) {
          const dx1 = getArg(0), dx2 = getArg(1), dy2 = getArg(2), dx3 = getArg(3);
          const dx4 = getArg(4), dx5 = getArg(5), dx6 = getArg(6);
          pathCurveTo(dx1, 0.0, dx2, dy2, dx3, 0.0);
          pathCurveTo(dx4, 0.0, dx5, -dy2, dx6, 0.0);
        }
        clearStack();
      } else if (b1 === 35) {
        // flex: 12 coords + fd (13 args)
        if (sp >= 12) {
          pathCurveTo(getArg(0), getArg(1), getArg(2), getArg(3), getArg(4), getArg(5));
          pathCurveTo(getArg(6), getArg(7), getArg(8), getArg(9), getArg(10), getArg(11));
        }
        clearStack();
      } else if (b1 === 36) {
        // hflex1: dx1 dy1 dx2 dy2 dx3 dx4 dx5 dy5 dx6 (9 args)
        if (sp >= 9) {
          const dy1 = getArg(1), dy2 = getArg(3), dy5 = getArg(7);
          const dy6 = -(dy1 + dy2 + dy5);
          pathCurveTo(getArg(0), dy1, getArg(2), dy2, getArg(4), 0.0);
          pathCurveTo(getArg(5), 0.0, getArg(6), dy5, getArg(8), dy6);
        }
        clearStack();
      } else if (b1 === 37) {
        // flex1: dx1 dy1 dx2 dy2 dx3 dy3 dx4 dy4 dx5 dy5 d6 (11 args)
        if (sp >= 11) {
          const dx = getArg(0) + getArg(2) + getArg(4) + getArg(6) + getArg(8);
          const dy = getArg(1) + getArg(3) + getArg(5) + getArg(7) + getArg(9);
          const d6 = getArg(10);
          const useX = Mathf.abs(dx) > Mathf.abs(dy);
          const dx6 = useX ? d6 : -dx;
          const dy6 = useX ? -dy : d6;
          pathCurveTo(getArg(0), getArg(1), getArg(2), getArg(3), getArg(4), getArg(5));
          pathCurveTo(getArg(6), getArg(7), getArg(8), getArg(9), dx6, dy6);
        }
        clearStack();
      }
    }
  }

  return opsExecuted + <i32>Mathf.abs(getCurRawX() + getCurRawY()) * 0;
}
