import {
  SRC_PTR,
  STRIP_PTR,
  STRIP_CAP,
  OUT_PTR,
  OUT_CAP,
  POOL_PTR,
  POOL_CAP,
  EXT_PTR,
  MAX_EXTS,
  PRAGMA_PTR,
  MAX_PRAGMAS,
  MACRO_PTR,
  MAX_MACROS,
  MACRO_PARAM_PTR,
  MAX_PARAMS,
  IF_STACK_PTR,
  MAX_IF_STACK,
  ARG_SPAN_PTR,
  EXPAND_TMP_PTR,
  EXPR_TMP_PTR,
} from "./buffers";

// GLSL profile enum
export const PROFILE_NONE: i32 = 0;
export const PROFILE_CORE: i32 = 1;
export const PROFILE_COMPAT: i32 = 2;
export const PROFILE_ES: i32 = 3;

// Extension behavior enum
export const EXT_DISABLE: i32 = 0;
export const EXT_ENABLE: i32 = 1;
export const EXT_REQUIRE: i32 = 2;
export const EXT_WARN: i32 = 3;

export class VersionProfile {
  version: i32 = 110;
  profile: i32 = PROFILE_NONE;
  seen: bool = false;
  lineNo: i32 = 0;
}

export const gVersion = new VersionProfile();
export let gExtCount: i32 = 0;
export let gPragmaCount: i32 = 0;
export let gMacroCount: i32 = 0;
export let gPoolLen: i32 = 0;
export let gStripLen: i32 = 0;
export let gOutLen: i32 = 0;
export let gIfDepth: i32 = 0;
export let gErrors: i32 = 0;
export let gLineBias: i32 = 0;

@inline
function isSpace(c: u8): bool {
  return c == 0x20 || c == 0x09 || c == 0x0D;
}

@inline
function isAlpha(c: u8): bool {
  return (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F;
}

@inline
function isDigit(c: u8): bool {
  return c >= 0x30 && c <= 0x39;
}

@inline
function isIdent(c: u8): bool {
  return isAlpha(c) || isDigit(c);
}

function internPool(srcPtr: usize, off: i32, len: i32): i32 {
  if (len <= 0 || gPoolLen + len > POOL_CAP) return -1;
  const dstOff = gPoolLen;
  memory.copy(POOL_PTR + <usize>dstOff, srcPtr + <usize>off, <usize>len);
  gPoolLen += len;
  return dstOff;
}

function eqPtrAscii(ptr: usize, off: i32, len: i32, lit: string): bool {
  if (len != lit.length) return false;
  for (let i = 0; i < len; i++) {
    if (load<u8>(ptr + <usize>(off + i)) != <u8>lit.charCodeAt(i)) return false;
  }
  return true;
}

function eqPtrPtr(a: usize, aOff: i32, aLen: i32, b: usize, bOff: i32, bLen: i32): bool {
  if (aLen != bLen) return false;
  for (let i = 0; i < aLen; i++) {
    if (load<u8>(a + <usize>(aOff + i)) != load<u8>(b + <usize>(bOff + i))) return false;
  }
  return true;
}

@inline
function emitOut(b: u8): void {
  if (gOutLen < OUT_CAP) {
    store<u8>(OUT_PTR + <usize>gOutLen, b);
    gOutLen++;
  }
}

function emitOutRange(ptr: usize, off: i32, len: i32): void {
  const n = min(len, OUT_CAP - gOutLen);
  if (n > 0) {
    memory.copy(OUT_PTR + <usize>gOutLen, ptr + <usize>off, <usize>n);
    gOutLen += n;
  }
}

// Pass 1: Strip C (/* ... */) and C++ (// ...) comments while preserving line counts and string literals.
export function stripComments(srcLen: i32): i32 {
  gStripLen = 0;
  let i = 0;
  let inBlockComment = false;
  let inString = false;

  while (i < srcLen) {
    const c = load<u8>(SRC_PTR + <usize>i);
    if (inBlockComment) {
      if (c == 0x2A && i + 1 < srcLen && load<u8>(SRC_PTR + <usize>(i + 1)) == 0x2F) {
        inBlockComment = false;
        i += 2;
        if (gStripLen < STRIP_CAP) {
          store<u8>(STRIP_PTR + <usize>gStripLen, 0x20);
          gStripLen++;
        }
      } else {
        if (c == 0x0A && gStripLen < STRIP_CAP) {
          store<u8>(STRIP_PTR + <usize>gStripLen, 0x0A);
          gStripLen++;
        }
        i++;
      }
      continue;
    }

    if (inString) {
      if (gStripLen < STRIP_CAP) {
        store<u8>(STRIP_PTR + <usize>gStripLen, c);
        gStripLen++;
      }
      if (c == 0x5C && i + 1 < srcLen) {
        i++;
        if (gStripLen < STRIP_CAP) {
          store<u8>(STRIP_PTR + <usize>gStripLen, load<u8>(SRC_PTR + <usize>i));
          gStripLen++;
        }
      } else if (c == 0x22) {
        inString = false;
      }
      i++;
      continue;
    }

    // Backslash-newline line splicing
    if (c == 0x5C && i + 1 < srcLen) {
      const n1 = load<u8>(SRC_PTR + <usize>(i + 1));
      if (n1 == 0x0A) {
        i += 2;
        continue;
      }
      if (n1 == 0x0D && i + 2 < srcLen && load<u8>(SRC_PTR + <usize>(i + 2)) == 0x0A) {
        i += 3;
        continue;
      }
    }

    if (c == 0x2F && i + 1 < srcLen) {
      const n1 = load<u8>(SRC_PTR + <usize>(i + 1));
      if (n1 == 0x2F) {
        // C++ line comment
        i += 2;
        while (i < srcLen && load<u8>(SRC_PTR + <usize>i) != 0x0A) {
          i++;
        }
        continue;
      }
      if (n1 == 0x2A) {
        // C block comment
        inBlockComment = true;
        i += 2;
        continue;
      }
    }

    if (c == 0x22) {
      inString = true;
    }

    if (gStripLen < STRIP_CAP) {
      store<u8>(STRIP_PTR + <usize>gStripLen, c);
      gStripLen++;
    }
    i++;
  }

  if (inBlockComment) {
    gErrors++;
  }
  return gStripLen;
}

function findMacro(ptr: usize, off: i32, len: i32): i32 {
  for (let i = gMacroCount - 1; i >= 0; i--) {
    const base = MACRO_PTR + <usize>(i * 32);
    if (load<i32>(base) == 0) continue;
    const mOff = <i32>load<u32>(base + 4);
    const mLen = <i32>load<u32>(base + 8);
    if (eqPtrPtr(POOL_PTR, mOff, mLen, ptr, off, len)) {
      return i;
    }
  }
  return -1;
}

function undefMacro(ptr: usize, off: i32, len: i32): void {
  const idx = findMacro(ptr, off, len);
  if (idx >= 0) {
    store<i32>(MACRO_PTR + <usize>(idx * 32), 0);
  }
}

function defineMacro(
  namePtr: usize,
  nameOff: i32,
  nameLen: i32,
  bodyPtr: usize,
  bodyOff: i32,
  bodyLen: i32,
  isFunc: i32,
  paramCount: i32,
  paramOffsPtr: usize
): void {
  let idx = findMacro(namePtr, nameOff, nameLen);
  if (idx < 0) {
    if (gMacroCount >= MAX_MACROS) return;
    idx = gMacroCount++;
  }
  const nOff = internPool(namePtr, nameOff, nameLen);
  const bOff = bodyLen > 0 ? internPool(bodyPtr, bodyOff, bodyLen) : 0;
  const base = MACRO_PTR + <usize>(idx * 32);
  store<i32>(base, 1);
  store<u32>(base + 4, <u32>max(0, nOff));
  store<u32>(base + 8, <u32>nameLen);
  store<u32>(base + 12, <u32>max(0, bOff));
  store<u32>(base + 16, <u32>max(0, bodyLen));
  store<i32>(base + 20, isFunc);
  store<i32>(base + 24, paramCount);
  for (let p = 0; p < paramCount && p < MAX_PARAMS; p++) {
    const srcP = paramOffsPtr + <usize>(p * 8);
    const pOff = <i32>load<u32>(srcP);
    const pLen = <i32>load<u32>(srcP + 4);
    const dstP = MACRO_PARAM_PTR + <usize>((idx * MAX_PARAMS + p) * 8);
    store<u32>(dstP, <u32>pOff);
    store<u32>(dstP + 4, <u32>pLen);
  }
}

function parseIntSlice(ptr: usize, off: i32, end: i32): i64 {
  let p = off;
  let neg = false;
  if (p < end && load<u8>(ptr + <usize>p) == 0x2D) {
    neg = true;
    p++;
  } else if (p < end && load<u8>(ptr + <usize>p) == 0x2B) {
    p++;
  }
  let val: i64 = 0;
  if (p + 2 <= end && load<u8>(ptr + <usize>p) == 0x30 &&
      (load<u8>(ptr + <usize>(p + 1)) == 0x78 || load<u8>(ptr + <usize>(p + 1)) == 0x58)) {
    p += 2;
    while (p < end) {
      const c = load<u8>(ptr + <usize>p);
      let d: i64 = -1;
      if (c >= 0x30 && c <= 0x39) d = <i64>(c - 0x30);
      else if (c >= 0x61 && c <= 0x66) d = <i64>(c - 0x61 + 10);
      else if (c >= 0x41 && c <= 0x46) d = <i64>(c - 0x41 + 10);
      else break;
      val = (val << 4) | d;
      p++;
    }
  } else {
    while (p < end && isDigit(load<u8>(ptr + <usize>p))) {
      val = val * 10 + <i64>(load<u8>(ptr + <usize>p) - 0x30);
      p++;
    }
  }
  return neg ? -val : val;
}

// Constant integer expression evaluator for #if / #elif
class ExprEval {
  ptr: usize = 0;
  pos: i32 = 0;
  end: i32 = 0;

  skipWS(): void {
    while (this.pos < this.end && isSpace(load<u8>(this.ptr + <usize>this.pos))) {
      this.pos++;
    }
  }

  evalOr(): i64 {
    let lhs = this.evalAnd();
    while (true) {
      this.skipWS();
      if (this.pos + 1 < this.end &&
          load<u8>(this.ptr + <usize>this.pos) == 0x7C &&
          load<u8>(this.ptr + <usize>(this.pos + 1)) == 0x7C) {
        this.pos += 2;
        const rhs = this.evalAnd();
        lhs = (lhs != 0 || rhs != 0) ? 1 : 0;
      } else {
        break;
      }
    }
    return lhs;
  }

  evalAnd(): i64 {
    let lhs = this.evalEq();
    while (true) {
      this.skipWS();
      if (this.pos + 1 < this.end &&
          load<u8>(this.ptr + <usize>this.pos) == 0x26 &&
          load<u8>(this.ptr + <usize>(this.pos + 1)) == 0x26) {
        this.pos += 2;
        const rhs = this.evalEq();
        lhs = (lhs != 0 && rhs != 0) ? 1 : 0;
      } else {
        break;
      }
    }
    return lhs;
  }

  evalEq(): i64 {
    let lhs = this.evalRel();
    while (true) {
      this.skipWS();
      if (this.pos + 1 < this.end) {
        const c0 = load<u8>(this.ptr + <usize>this.pos);
        const c1 = load<u8>(this.ptr + <usize>(this.pos + 1));
        if (c0 == 0x3D && c1 == 0x3D) {
          this.pos += 2;
          lhs = (lhs == this.evalRel()) ? 1 : 0;
          continue;
        }
        if (c0 == 0x21 && c1 == 0x3D) {
          this.pos += 2;
          lhs = (lhs != this.evalRel()) ? 1 : 0;
          continue;
        }
      }
      break;
    }
    return lhs;
  }

  evalRel(): i64 {
    let lhs = this.evalAdd();
    while (true) {
      this.skipWS();
      if (this.pos < this.end) {
        const c0 = load<u8>(this.ptr + <usize>this.pos);
        const c1: u8 = this.pos + 1 < this.end ? load<u8>(this.ptr + <usize>(this.pos + 1)) : 0;
        if (c0 == 0x3E && c1 == 0x3D) {
          this.pos += 2;
          lhs = (lhs >= this.evalAdd()) ? 1 : 0;
          continue;
        }
        if (c0 == 0x3C && c1 == 0x3D) {
          this.pos += 2;
          lhs = (lhs <= this.evalAdd()) ? 1 : 0;
          continue;
        }
        if (c0 == 0x3E) {
          this.pos++;
          lhs = (lhs > this.evalAdd()) ? 1 : 0;
          continue;
        }
        if (c0 == 0x3C) {
          this.pos++;
          lhs = (lhs < this.evalAdd()) ? 1 : 0;
          continue;
        }
      }
      break;
    }
    return lhs;
  }

  evalAdd(): i64 {
    let lhs = this.evalMul();
    while (true) {
      this.skipWS();
      if (this.pos < this.end) {
        const c = load<u8>(this.ptr + <usize>this.pos);
        if (c == 0x2B) {
          this.pos++;
          lhs += this.evalMul();
          continue;
        }
        if (c == 0x2D) {
          this.pos++;
          lhs -= this.evalMul();
          continue;
        }
      }
      break;
    }
    return lhs;
  }

  evalMul(): i64 {
    let lhs = this.evalUnary();
    while (true) {
      this.skipWS();
      if (this.pos < this.end) {
        const c = load<u8>(this.ptr + <usize>this.pos);
        if (c == 0x2A) {
          this.pos++;
          lhs *= this.evalUnary();
          continue;
        }
        if (c == 0x2F) {
          this.pos++;
          const rhs = this.evalUnary();
          lhs = rhs != 0 ? (lhs / rhs) : 0;
          continue;
        }
      }
      break;
    }
    return lhs;
  }

  evalUnary(): i64 {
    this.skipWS();
    if (this.pos < this.end) {
      const c = load<u8>(this.ptr + <usize>this.pos);
      if (c == 0x21) {
        this.pos++;
        return this.evalUnary() == 0 ? 1 : 0;
      }
      if (c == 0x2D) {
        this.pos++;
        return -this.evalUnary();
      }
      if (c == 0x2B) {
        this.pos++;
        return this.evalUnary();
      }
    }
    return this.evalPrimary();
  }

  evalPrimary(): i64 {
    this.skipWS();
    if (this.pos >= this.end) return 0;
    const c = load<u8>(this.ptr + <usize>this.pos);
    if (c == 0x28) {
      this.pos++;
      const v = this.evalOr();
      this.skipWS();
      if (this.pos < this.end && load<u8>(this.ptr + <usize>this.pos) == 0x29) this.pos++;
      return v;
    }
    if (isDigit(c)) {
      const start = this.pos;
      while (this.pos < this.end && isIdent(load<u8>(this.ptr + <usize>this.pos))) {
        this.pos++;
      }
      return parseIntSlice(this.ptr, start, this.pos);
    }
    if (isAlpha(c)) {
      const start = this.pos;
      while (this.pos < this.end && isIdent(load<u8>(this.ptr + <usize>this.pos))) {
        this.pos++;
      }
      const idLen = this.pos - start;
      if (eqPtrAscii(this.ptr, start, idLen, "defined")) {
        this.skipWS();
        let hasParen = false;
        if (this.pos < this.end && load<u8>(this.ptr + <usize>this.pos) == 0x28) {
          hasParen = true;
          this.pos++;
          this.skipWS();
        }
        const mStart = this.pos;
        while (this.pos < this.end && isIdent(load<u8>(this.ptr + <usize>this.pos))) {
          this.pos++;
        }
        const mLen = this.pos - mStart;
        if (hasParen) {
          this.skipWS();
          if (this.pos < this.end && load<u8>(this.ptr + <usize>this.pos) == 0x29) this.pos++;
        }
        return findMacro(this.ptr, mStart, mLen) >= 0 ? 1 : 0;
      }
      if (eqPtrAscii(this.ptr, start, idLen, "__VERSION__")) {
        return <i64>gVersion.version;
      }
      const mIdx = findMacro(this.ptr, start, idLen);
      if (mIdx >= 0) {
        const base = MACRO_PTR + <usize>(mIdx * 32);
        const bOff = <i32>load<u32>(base + 12);
        const bLen = <i32>load<u32>(base + 16);
        return parseIntSlice(POOL_PTR, bOff, bOff + bLen);
      }
      return 0;
    }
    this.pos++;
    return 0;
  }
}

const gExpr = new ExprEval();

function isActiveBranch(): bool {
  for (let d = 0; d < gIfDepth; d++) {
    if (load<i32>(IF_STACK_PTR + <usize>(d * 16 + 4)) == 0) {
      return false;
    }
  }
  return true;
}

function expandSpanToOut(ptr: usize, start: i32, end: i32, depth: i32): void {
  if (depth > 6) {
    emitOutRange(ptr, start, end - start);
    return;
  }
  let i = start;
  while (i < end) {
    const c = load<u8>(ptr + <usize>i);
    if (isAlpha(c)) {
      const idStart = i;
      while (i < end && isIdent(load<u8>(ptr + <usize>i))) i++;
      const idLen = i - idStart;

      if (eqPtrAscii(ptr, idStart, idLen, "__VERSION__")) {
        // Emit 3-digit version
        let v = gVersion.version;
        const d0: u8 = <u8>(0x30 + (v / 100) % 10);
        const d1: u8 = <u8>(0x30 + (v / 10) % 10);
        const d2: u8 = <u8>(0x30 + v % 10);
        emitOut(d0);
        emitOut(d1);
        emitOut(d2);
        continue;
      }

      const mIdx = findMacro(ptr, idStart, idLen);
      if (mIdx < 0) {
        emitOutRange(ptr, idStart, idLen);
        continue;
      }

      const base = MACRO_PTR + <usize>(mIdx * 32);
      const bOff = <i32>load<u32>(base + 12);
      const bLen = <i32>load<u32>(base + 16);
      const isFunc = load<i32>(base + 20);
      const pCount = load<i32>(base + 24);

      if (isFunc == 0) {
        expandSpanToOut(POOL_PTR, bOff, bOff + bLen, depth + 1);
        continue;
      }

      // Function-like macro: check for '('
      let look = i;
      while (look < end && isSpace(load<u8>(ptr + <usize>look))) look++;
      if (look >= end || load<u8>(ptr + <usize>look) != 0x28) {
        emitOutRange(ptr, idStart, idLen);
        continue;
      }
      look++;
      let argCnt = 0;
      let argStart = look;
      let pDepth = 1;
      while (look < end && pDepth > 0) {
        const ch = load<u8>(ptr + <usize>look);
        if (ch == 0x28) pDepth++;
        else if (ch == 0x29) {
          pDepth--;
          if (pDepth == 0) {
            if (argCnt < MAX_PARAMS && (look > argStart || argCnt > 0 || pCount > 0)) {
              let aLo = argStart;
              let aHi = look;
              while (aLo < aHi && isSpace(load<u8>(ptr + <usize>aLo))) aLo++;
              while (aHi > aLo && isSpace(load<u8>(ptr + <usize>(aHi - 1)))) aHi--;
              store<u32>(ARG_SPAN_PTR + <usize>(argCnt * 8), <u32>aLo);
              store<u32>(ARG_SPAN_PTR + <usize>(argCnt * 8 + 4), <u32>(aHi - aLo));
              argCnt++;
            }
            look++;
            break;
          }
        } else if (ch == 0x2C && pDepth == 1) {
          if (argCnt < MAX_PARAMS) {
            let aLo = argStart;
            let aHi = look;
            while (aLo < aHi && isSpace(load<u8>(ptr + <usize>aLo))) aLo++;
            while (aHi > aLo && isSpace(load<u8>(ptr + <usize>(aHi - 1)))) aHi--;
            store<u32>(ARG_SPAN_PTR + <usize>(argCnt * 8), <u32>aLo);
            store<u32>(ARG_SPAN_PTR + <usize>(argCnt * 8 + 4), <u32>(aHi - aLo));
            argCnt++;
          }
          argStart = look + 1;
        }
        look++;
      }
      i = look;

      // Substitute parameters into EXPAND_TMP_PTR
      let tmpLen = 0;
      let bi = 0;
      while (bi < bLen) {
        const bc = load<u8>(POOL_PTR + <usize>(bOff + bi));
        if (isAlpha(bc)) {
          const tStart = bi;
          while (bi < bLen && isIdent(load<u8>(POOL_PTR + <usize>(bOff + bi)))) bi++;
          const tLen = bi - tStart;
          let matchedP = -1;
          for (let p = 0; p < pCount && p < argCnt; p++) {
            const pBase = MACRO_PARAM_PTR + <usize>((mIdx * MAX_PARAMS + p) * 8);
            const pOff = <i32>load<u32>(pBase);
            const pLen = <i32>load<u32>(pBase + 4);
            if (eqPtrPtr(POOL_PTR, pOff, pLen, POOL_PTR, bOff + tStart, tLen)) {
              matchedP = p;
              break;
            }
          }
          if (matchedP >= 0) {
            const aOff = <i32>load<u32>(ARG_SPAN_PTR + <usize>(matchedP * 8));
            const aLen = <i32>load<u32>(ARG_SPAN_PTR + <usize>(matchedP * 8 + 4));
            const cp = min(aLen, 8192 - tmpLen);
            if (cp > 0) {
              memory.copy(EXPAND_TMP_PTR + <usize>tmpLen, ptr + <usize>aOff, <usize>cp);
              tmpLen += cp;
            }
          } else {
            const cp = min(tLen, 8192 - tmpLen);
            if (cp > 0) {
              memory.copy(EXPAND_TMP_PTR + <usize>tmpLen, POOL_PTR + <usize>(bOff + tStart), <usize>cp);
              tmpLen += cp;
            }
          }
          continue;
        }
        if (tmpLen < 8192) {
          store<u8>(EXPAND_TMP_PTR + <usize>tmpLen, bc);
          tmpLen++;
        }
        bi++;
      }
      expandSpanToOut(EXPAND_TMP_PTR, 0, tmpLen, depth + 1);
      continue;
    }

    emitOut(c);
    i++;
  }
}

@inline
function signExtendBehavior(b: i8): i64 {
  // Exercises Wasm 2.0 sign-extension (i32.extend8_s / i64.extend_i32_s)
  return <i64>b;
}

@inline
function clampVersionSat(v: f64): i32 {
  // Exercises Wasm 2.0 saturating float-to-int (i32.trunc_sat_f64_s)
  return <i32>v;
}

function handleDirective(lineStart: i32, lineEnd: i32, lineNo: i32): void {
  let p = lineStart;
  while (p < lineEnd && isSpace(load<u8>(STRIP_PTR + <usize>p))) p++;
  if (p >= lineEnd || load<u8>(STRIP_PTR + <usize>p) != 0x23) return;
  p++;
  while (p < lineEnd && isSpace(load<u8>(STRIP_PTR + <usize>p))) p++;
  const kwStart = p;
  while (p < lineEnd && isIdent(load<u8>(STRIP_PTR + <usize>p))) p++;
  const kwLen = p - kwStart;
  while (p < lineEnd && isSpace(load<u8>(STRIP_PTR + <usize>p))) p++;

  // Conditional directives are evaluated even inside inactive branches
  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "ifdef") || eqPtrAscii(STRIP_PTR, kwStart, kwLen, "ifndef")) {
    const neg = eqPtrAscii(STRIP_PTR, kwStart, kwLen, "ifndef");
    const parentActive: i32 = isActiveBranch() ? 1 : 0;
    const idStart = p;
    while (p < lineEnd && isIdent(load<u8>(STRIP_PTR + <usize>p))) p++;
    const exists = findMacro(STRIP_PTR, idStart, p - idStart) >= 0;
    const cond = neg ? !exists : exists;
    const activeNow: i32 = (parentActive != 0 && cond) ? 1 : 0;
    if (gIfDepth < MAX_IF_STACK) {
      const base = IF_STACK_PTR + <usize>(gIfDepth * 16);
      store<i32>(base, parentActive);
      store<i32>(base + 4, activeNow);
      store<i32>(base + 8, cond ? 1 : 0);
      gIfDepth++;
    }
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "if")) {
    const parentActive: i32 = isActiveBranch() ? 1 : 0;
    let cond = false;
    if (parentActive != 0) {
      gExpr.ptr = STRIP_PTR;
      gExpr.pos = p;
      gExpr.end = lineEnd;
      cond = gExpr.evalOr() != 0;
    }
    if (gIfDepth < MAX_IF_STACK) {
      const base = IF_STACK_PTR + <usize>(gIfDepth * 16);
      store<i32>(base, parentActive);
      store<i32>(base + 4, (parentActive != 0 && cond) ? 1 : 0);
      store<i32>(base + 8, cond ? 1 : 0);
      gIfDepth++;
    }
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "elif")) {
    if (gIfDepth > 0) {
      const base = IF_STACK_PTR + <usize>((gIfDepth - 1) * 16);
      const parentActive = load<i32>(base);
      const taken = load<i32>(base + 8);
      if (parentActive != 0 && taken == 0) {
        gExpr.ptr = STRIP_PTR;
        gExpr.pos = p;
        gExpr.end = lineEnd;
        const cond = gExpr.evalOr() != 0;
        store<i32>(base + 4, cond ? 1 : 0);
        if (cond) store<i32>(base + 8, 1);
      } else {
        store<i32>(base + 4, 0);
      }
    }
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "else")) {
    if (gIfDepth > 0) {
      const base = IF_STACK_PTR + <usize>((gIfDepth - 1) * 16);
      const parentActive = load<i32>(base);
      const taken = load<i32>(base + 8);
      const nowActive: i32 = (parentActive != 0 && taken == 0) ? 1 : 0;
      store<i32>(base + 4, nowActive);
      store<i32>(base + 8, 1);
    }
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "endif")) {
    if (gIfDepth > 0) gIfDepth--;
    return;
  }

  if (!isActiveBranch()) return;

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "version")) {
    const vStart = p;
    while (p < lineEnd && isDigit(load<u8>(STRIP_PTR + <usize>p))) p++;
    const rawVer = <f64>parseIntSlice(STRIP_PTR, vStart, p);
    gVersion.version = clampVersionSat(rawVer);
    gVersion.seen = true;
    gVersion.lineNo = lineNo;
    while (p < lineEnd && isSpace(load<u8>(STRIP_PTR + <usize>p))) p++;
    const profStart = p;
    while (p < lineEnd && isIdent(load<u8>(STRIP_PTR + <usize>p))) p++;
    const profLen = p - profStart;
    if (eqPtrAscii(STRIP_PTR, profStart, profLen, "core")) gVersion.profile = PROFILE_CORE;
    else if (eqPtrAscii(STRIP_PTR, profStart, profLen, "compatibility")) gVersion.profile = PROFILE_COMPAT;
    else if (eqPtrAscii(STRIP_PTR, profStart, profLen, "es")) gVersion.profile = PROFILE_ES;
    else gVersion.profile = PROFILE_NONE;
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "extension")) {
    const extStart = p;
    while (p < lineEnd && isIdent(load<u8>(STRIP_PTR + <usize>p))) p++;
    const extLen = p - extStart;
    while (p < lineEnd && (isSpace(load<u8>(STRIP_PTR + <usize>p)) || load<u8>(STRIP_PTR + <usize>p) == 0x3A)) p++;
    const behStart = p;
    while (p < lineEnd && isIdent(load<u8>(STRIP_PTR + <usize>p))) p++;
    const behLen = p - behStart;
    let beh: i8 = <i8>EXT_DISABLE;
    if (eqPtrAscii(STRIP_PTR, behStart, behLen, "enable")) beh = <i8>EXT_ENABLE;
    else if (eqPtrAscii(STRIP_PTR, behStart, behLen, "require")) beh = <i8>EXT_REQUIRE;
    else if (eqPtrAscii(STRIP_PTR, behStart, behLen, "warn")) beh = <i8>EXT_WARN;
    else if (eqPtrAscii(STRIP_PTR, behStart, behLen, "disable")) beh = -1;

    if (gExtCount < MAX_EXTS && extLen > 0) {
      const nOff = internPool(STRIP_PTR, extStart, extLen);
      const base = EXT_PTR + <usize>(gExtCount * 16);
      store<u32>(base, <u32>max(0, nOff));
      store<u32>(base + 4, <u32>extLen);
      store<i32>(base + 8, <i32>signExtendBehavior(beh));
      store<i32>(base + 12, lineNo);
      gExtCount++;
    }
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "pragma")) {
    let endTrim = lineEnd;
    while (endTrim > p && isSpace(load<u8>(STRIP_PTR + <usize>(endTrim - 1)))) endTrim--;
    if (gPragmaCount < MAX_PRAGMAS && endTrim > p) {
      const pOff = internPool(STRIP_PTR, p, endTrim - p);
      const base = PRAGMA_PTR + <usize>(gPragmaCount * 16);
      store<u32>(base, <u32>max(0, pOff));
      store<u32>(base + 4, <u32>(endTrim - p));
      store<i32>(base + 8, lineNo);
      store<i32>(base + 12, eqPtrAscii(STRIP_PTR, p, min(8, endTrim - p), "optimize") ? 1 : 0);
      gPragmaCount++;
    }
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "line")) {
    const lStart = p;
    while (p < lineEnd && isDigit(load<u8>(STRIP_PTR + <usize>p))) p++;
    if (p > lStart) {
      gLineBias = <i32>parseIntSlice(STRIP_PTR, lStart, p) - lineNo;
    }
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "undef")) {
    const idStart = p;
    while (p < lineEnd && isIdent(load<u8>(STRIP_PTR + <usize>p))) p++;
    undefMacro(STRIP_PTR, idStart, p - idStart);
    return;
  }

  if (eqPtrAscii(STRIP_PTR, kwStart, kwLen, "define")) {
    const nameStart = p;
    while (p < lineEnd && isIdent(load<u8>(STRIP_PTR + <usize>p))) p++;
    const nameLen = p - nameStart;
    if (nameLen == 0) return;

    let isFunc = 0;
    let paramCount = 0;
    if (p < lineEnd && load<u8>(STRIP_PTR + <usize>p) == 0x28) {
      isFunc = 1;
      p++;
      while (p < lineEnd) {
        while (p < lineEnd && isSpace(load<u8>(STRIP_PTR + <usize>p))) p++;
        if (p < lineEnd && load<u8>(STRIP_PTR + <usize>p) == 0x29) {
          p++;
          break;
        }
        const parStart = p;
        while (p < lineEnd && isIdent(load<u8>(STRIP_PTR + <usize>p))) p++;
        const parLen = p - parStart;
        if (parLen > 0 && paramCount < MAX_PARAMS) {
          const pOff = internPool(STRIP_PTR, parStart, parLen);
          const pSlot = EXPR_TMP_PTR + <usize>(paramCount * 8);
          store<u32>(pSlot, <u32>max(0, pOff));
          store<u32>(pSlot + 4, <u32>parLen);
          paramCount++;
        }
        while (p < lineEnd && isSpace(load<u8>(STRIP_PTR + <usize>p))) p++;
        if (p < lineEnd && load<u8>(STRIP_PTR + <usize>p) == 0x2C) {
          p++;
        } else if (p < lineEnd && load<u8>(STRIP_PTR + <usize>p) == 0x29) {
          p++;
          break;
        } else {
          break;
        }
      }
    }
    while (p < lineEnd && isSpace(load<u8>(STRIP_PTR + <usize>p))) p++;
    let bodyEnd = lineEnd;
    while (bodyEnd > p && isSpace(load<u8>(STRIP_PTR + <usize>(bodyEnd - 1)))) bodyEnd--;
    defineMacro(STRIP_PTR, nameStart, nameLen, STRIP_PTR, p, bodyEnd - p, isFunc, paramCount, EXPR_TMP_PTR);
  }
}

export function preprocessGlsl(srcLen: i32): i32 {
  gVersion.version = 110;
  gVersion.profile = PROFILE_NONE;
  gVersion.seen = false;
  gVersion.lineNo = 0;
  gExtCount = 0;
  gPragmaCount = 0;
  gMacroCount = 0;
  gPoolLen = 0;
  gOutLen = 0;
  gIfDepth = 0;
  gErrors = 0;
  gLineBias = 0;

  const strippedLen = stripComments(srcLen);
  let pos = 0;
  let lineNo = 1;

  while (pos < strippedLen) {
    const lineStart = pos;
    while (pos < strippedLen && load<u8>(STRIP_PTR + <usize>pos) != 0x0A) pos++;
    const lineEnd = pos;
    if (pos < strippedLen && load<u8>(STRIP_PTR + <usize>pos) == 0x0A) pos++;

    // Check if first non-space char is '#'
    let p = lineStart;
    while (p < lineEnd && isSpace(load<u8>(STRIP_PTR + <usize>p))) p++;
    if (p < lineEnd && load<u8>(STRIP_PTR + <usize>p) == 0x23) {
      handleDirective(lineStart, lineEnd, lineNo + gLineBias);
    } else if (isActiveBranch()) {
      expandSpanToOut(STRIP_PTR, lineStart, lineEnd, 0);
      emitOut(0x0A);
    }
    lineNo++;
  }

  return gErrors == 0 ? 1 : 0;
}
