import {
  bytesEqual,
  emitOutByte,
  emitOutBytes,
  findFragment,
  fragBuf,
  fragMeta,
  getNodeField,
  KV_BUILTIN,
  KV_COOKIE,
  KV_HEADER,
  KV_QUERY,
  kvArena,
  kvMeta,
  lookupKV,
  NODE_ATTEMPT,
  NODE_CHOOSE,
  NODE_EXCEPT,
  NODE_INCLUDE,
  NODE_INLINE,
  NODE_OTHERWISE,
  NODE_REMOVE,
  NODE_ROOT,
  NODE_TEXT,
  NODE_TRY,
  NODE_VARS,
  NODE_WHEN,
  outBuf,
  outLen,
  registerInlineFragment,
  srcBuf,
  tempBuf,
  tempBuf2,
  TEMP_BUF_CAP,
  writeAsciiToBuf,
} from "./buffers";

// Resolve $(VAR{key}|default) into dstBuf, returning bytes written
export function interpolateVars(inPtr: usize, inLen: i32, dstPtr: usize, dstCap: i32): i32 {
  let out = 0;
  let i = 0;
  const kCookie = writeAsciiToBuf(tempBuf2, "HTTP_COOKIE");
  const kHeader = writeAsciiToBuf(tempBuf2 + 32, "HTTP_HEADER");
  const kQuery  = writeAsciiToBuf(tempBuf2 + 64, "QUERY_STRING");

  while (i < inLen) {
    if (i + 2 < inLen && load<u8>(inPtr + <usize>i) == 36 && load<u8>(inPtr + <usize>(i + 1)) == 40) { // '$('
      const start = i + 2;
      let end = start;
      while (end < inLen && load<u8>(inPtr + <usize>end) != 41) end++; // ')'
      if (end < inLen) {
        // Check optional '|default'
        let pipe = -1;
        for (let k = start; k < end; k++) {
          if (load<u8>(inPtr + <usize>k) == 124) { pipe = k; break; }
        }
        const exprEnd = pipe >= 0 ? pipe : end;
        // Check optional '{key}'
        let brace = -1;
        let braceEnd = -1;
        for (let k = start; k < exprEnd; k++) {
          const ch = load<u8>(inPtr + <usize>k);
          if (ch == 123 && brace < 0) brace = k;
          if (ch == 125) braceEnd = k;
        }
        let kvIdx = -1;
        if (brace >= 0 && braceEnd > brace) {
          const vPtr = inPtr + <usize>start;
          const vLen = brace - start;
          const keyPtr = inPtr + <usize>(brace + 1);
          const keyLen = braceEnd - brace - 1;
          if (bytesEqual(vPtr, vLen, tempBuf2, kCookie)) {
            kvIdx = lookupKV(KV_COOKIE, keyPtr, keyLen);
          } else if (bytesEqual(vPtr, vLen, tempBuf2 + 32, kHeader)) {
            kvIdx = lookupKV(KV_HEADER, keyPtr, keyLen);
          } else if (bytesEqual(vPtr, vLen, tempBuf2 + 64, kQuery)) {
            kvIdx = lookupKV(KV_QUERY, keyPtr, keyLen);
          }
        } else {
          kvIdx = lookupKV(KV_BUILTIN, inPtr + <usize>start, exprEnd - start);
        }

        if (kvIdx >= 0) {
          const meta = kvMeta + <usize>(kvIdx * 20);
          const vOff = load<i32>(meta + 12);
          const vLen = load<i32>(meta + 16);
          const n = vLen < (dstCap - out) ? vLen : (dstCap - out);
          if (n > 0) {
            memory.copy(dstPtr + <usize>out, kvArena + <usize>vOff, <usize>n);
            out += n;
          }
        } else if (pipe >= 0) {
          const defPtr = inPtr + <usize>(pipe + 1);
          const defLen = end - (pipe + 1);
          const n = defLen < (dstCap - out) ? defLen : (dstCap - out);
          if (n > 0) {
            memory.copy(dstPtr + <usize>out, defPtr, <usize>n);
            out += n;
          }
        }
        i = end + 1;
        continue;
      }
    }
    if (out < dstCap) {
      store<u8>(dstPtr + <usize>out, load<u8>(inPtr + <usize>i));
      out++;
    }
    i++;
  }
  return out;
}

// Expression evaluator over interpolated test expression string
class ExprParser {
  ptr: usize;
  len: i32;
  pos: i32;

  constructor(ptr: usize, len: i32) {
    this.ptr = ptr;
    this.len = len;
    this.pos = 0;
  }

  skipWS(): void {
    while (this.pos < this.len) {
      const c = load<u8>(this.ptr + <usize>this.pos);
      if (c == 32 || c == 9 || c == 10 || c == 13) this.pos++;
      else break;
    }
  }

  evalOr(): bool {
    let left = this.evalAnd();
    while (true) {
      this.skipWS();
      if (this.pos + 1 < this.len &&
          load<u8>(this.ptr + <usize>this.pos) == 124 &&
          load<u8>(this.ptr + <usize>(this.pos + 1)) == 124) {
        this.pos += 2;
        const right = this.evalAnd();
        left = left || right;
      } else {
        break;
      }
    }
    return left;
  }

  evalAnd(): bool {
    let left = this.evalUnary();
    while (true) {
      this.skipWS();
      if (this.pos + 1 < this.len &&
          load<u8>(this.ptr + <usize>this.pos) == 38 &&
          load<u8>(this.ptr + <usize>(this.pos + 1)) == 38) {
        this.pos += 2;
        const right = this.evalUnary();
        left = left && right;
      } else {
        break;
      }
    }
    return left;
  }

  evalUnary(): bool {
    this.skipWS();
    if (this.pos < this.len && load<u8>(this.ptr + <usize>this.pos) == 33) {
      // Check it's not '!='
      if (this.pos + 1 >= this.len || load<u8>(this.ptr + <usize>(this.pos + 1)) != 61) {
        this.pos++;
        return !this.evalUnary();
      }
    }
    if (this.pos < this.len && load<u8>(this.ptr + <usize>this.pos) == 40) {
      this.pos++;
      const v = this.evalOr();
      this.skipWS();
      if (this.pos < this.len && load<u8>(this.ptr + <usize>this.pos) == 41) this.pos++;
      return v;
    }
    return this.evalComparison();
  }

  readOperand(outIsNum: usize, outNum: usize, outPtr: usize, outLen: usize): void {
    this.skipWS();
    if (this.pos >= this.len) {
      store<i32>(outIsNum, 0);
      store<usize>(outPtr, 0);
      store<i32>(outLen, 0);
      return;
    }
    const ch = load<u8>(this.ptr + <usize>this.pos);
    if (ch == 39 || ch == 34) { // quoted string
      const q = ch;
      this.pos++;
      const s = this.pos;
      while (this.pos < this.len && load<u8>(this.ptr + <usize>this.pos) != q) this.pos++;
      const e = this.pos;
      if (this.pos < this.len) this.pos++;
      store<i32>(outIsNum, 0);
      store<usize>(outPtr, this.ptr + <usize>s);
      store<i32>(outLen, e - s);
      return;
    }
    // Check number
    if ((ch >= 48 && ch <= 57) || (ch == 45 && this.pos + 1 < this.len && load<u8>(this.ptr + <usize>(this.pos + 1)) >= 48 && load<u8>(this.ptr + <usize>(this.pos + 1)) <= 57)) {
      const s = this.pos;
      let neg = false;
      if (ch == 45) { neg = true; this.pos++; }
      let v: i32 = 0;
      while (this.pos < this.len) {
        const d = load<u8>(this.ptr + <usize>this.pos);
        if (d < 48 || d > 57) break;
        v = v * 10 + <i32>(d - 48);
        this.pos++;
      }
      store<i32>(outIsNum, 1);
      store<i32>(outNum, neg ? -v : v);
      store<usize>(outPtr, this.ptr + <usize>s);
      store<i32>(outLen, this.pos - s);
      return;
    }
    // Bare token
    const s = this.pos;
    while (this.pos < this.len) {
      const c = load<u8>(this.ptr + <usize>this.pos);
      if (c == 32 || c == 9 || c == 61 || c == 33 || c == 60 || c == 62 || c == 38 || c == 124 || c == 41) break;
      this.pos++;
    }
    store<i32>(outIsNum, 0);
    store<usize>(outPtr, this.ptr + <usize>s);
    store<i32>(outLen, this.pos - s);
  }

  evalComparison(): bool {
    const scratch = tempBuf2 + 128;
    this.readOperand(scratch, scratch + 4, scratch + 8, scratch + 16);
    const lNumFlag = load<i32>(scratch);
    const lNum = load<i32>(scratch + 4);
    const lPtr = load<usize>(scratch + 8);
    const lLen = load<i32>(scratch + 16);

    this.skipWS();
    if (this.pos >= this.len) return lLen > 0;
    const c0 = load<u8>(this.ptr + <usize>this.pos);
    const c1 = this.pos + 1 < this.len ? load<u8>(this.ptr + <usize>(this.pos + 1)) : 0;

    let op = 0; // 1:==, 2:!=, 3:<, 4:<=, 5:>, 6:>=, 7:has
    if (c0 == 61 && c1 == 61) { op = 1; this.pos += 2; }
    else if (c0 == 33 && c1 == 61) { op = 2; this.pos += 2; }
    else if (c0 == 60 && c1 == 61) { op = 4; this.pos += 2; }
    else if (c0 == 62 && c1 == 61) { op = 6; this.pos += 2; }
    else if (c0 == 60) { op = 3; this.pos += 1; }
    else if (c0 == 62) { op = 5; this.pos += 1; }
    else if (this.pos + 3 <= this.len && c0 == 104 && c1 == 97 && load<u8>(this.ptr + <usize>(this.pos + 2)) == 115) {
      op = 7; this.pos += 3;
    } else {
      return lNumFlag != 0 ? (lNum != 0) : (lLen > 0);
    }

    this.readOperand(scratch, scratch + 4, scratch + 8, scratch + 16);
    const rNumFlag = load<i32>(scratch);
    const rNum = load<i32>(scratch + 4);
    const rPtr = load<usize>(scratch + 8);
    const rLen = load<i32>(scratch + 16);

    if (op == 1) {
      if (lNumFlag != 0 && rNumFlag != 0) return lNum == rNum;
      return bytesEqual(lPtr, lLen, rPtr, rLen);
    }
    if (op == 2) {
      if (lNumFlag != 0 && rNumFlag != 0) return lNum != rNum;
      return !bytesEqual(lPtr, lLen, rPtr, rLen);
    }
    if (op == 7) {
      if (rLen == 0) return true;
      for (let i = 0; i + rLen <= lLen; i++) {
        if (bytesEqual(lPtr + <usize>i, rLen, rPtr, rLen)) return true;
      }
      return false;
    }

    // Numeric comparison (parse string as int if needed)
    let lv = lNumFlag != 0 ? lNum : parseIntBytes(lPtr, lLen);
    let rv = rNumFlag != 0 ? rNum : parseIntBytes(rPtr, rLen);
    if (op == 3) return lv < rv;
    if (op == 4) return lv <= rv;
    if (op == 5) return lv > rv;
    return lv >= rv;
  }
}

function parseIntBytes(ptr: usize, len: i32): i32 {
  if (len <= 0) return 0;
  let i = 0;
  let neg = false;
  if (load<u8>(ptr) == 45) { neg = true; i++; }
  let v = 0;
  while (i < len) {
    const c = load<u8>(ptr + <usize>i);
    if (c < 48 || c > 57) break;
    v = v * 10 + <i32>(c - 48);
    i++;
  }
  return neg ? -v : v;
}

function evalTestExpr(rawStart: i32, rawEnd: i32): bool {
  const len = rawEnd - rawStart;
  if (len <= 0) return false;
  const n = interpolateVars(srcBuf + <usize>rawStart, len, tempBuf, TEMP_BUF_CAP);
  const parser = new ExprParser(tempBuf, n);
  return parser.evalOr();
}

// Evaluate AST node, returning false only if an include failed without onerror="continue"
export function evalNode(node: i32, depth: i32): bool {
  if (node < 0 || depth > 4) return true;
  const kind = getNodeField(node, 0);

  if (kind == NODE_ROOT) {
    let ch = getNodeField(node, 8);
    while (ch >= 0) {
      evalNode(ch, depth);
      ch = getNodeField(ch, 9);
    }
    return true;
  }

  if (kind == NODE_TEXT) {
    const s = getNodeField(node, 1);
    const e = getNodeField(node, 2);
    emitOutBytes(srcBuf + <usize>s, e - s);
    return true;
  }

  if (kind == NODE_VARS) {
    let ch = getNodeField(node, 8);
    while (ch >= 0) {
      if (getNodeField(ch, 0) == NODE_TEXT) {
        const s = getNodeField(ch, 1);
        const e = getNodeField(ch, 2);
        const n = interpolateVars(srcBuf + <usize>s, e - s, tempBuf, TEMP_BUF_CAP);
        emitOutBytes(tempBuf, n);
      } else {
        evalNode(ch, depth);
      }
      ch = getNodeField(ch, 9);
    }
    return true;
  }

  if (kind == NODE_REMOVE) {
    return true;
  }

  if (kind == NODE_INLINE) {
    const ks = getNodeField(node, 1);
    const ke = getNodeField(node, 2);
    const bs = getNodeField(node, 3);
    const be = getNodeField(node, 4);
    registerInlineFragment(srcBuf + <usize>ks, ke - ks, srcBuf + <usize>bs, be - bs);
    return true;
  }

  if (kind == NODE_INCLUDE) {
    const ss = getNodeField(node, 1);
    const se = getNodeField(node, 2);
    const uLen = interpolateVars(srcBuf + <usize>ss, se - ss, tempBuf, TEMP_BUF_CAP);
    let fIdx = findFragment(tempBuf, uLen);
    if (fIdx >= 0) {
      const meta = fragMeta + <usize>(fIdx * 24);
      const status = load<i32>(meta + 16);
      if (status == 200) {
        const bOff = load<i32>(meta + 8);
        const bLen = load<i32>(meta + 12);
        emitOutBytes(fragBuf + <usize>bOff, bLen);
        return true;
      }
    }
    // Primary failed; check alt attribute
    const as0 = getNodeField(node, 3);
    const ae0 = getNodeField(node, 4);
    if (ae0 > as0) {
      const aLen = interpolateVars(srcBuf + <usize>as0, ae0 - as0, tempBuf, TEMP_BUF_CAP);
      const altIdx = findFragment(tempBuf, aLen);
      if (altIdx >= 0) {
        const meta = fragMeta + <usize>(altIdx * 24);
        if (load<i32>(meta + 16) == 200) {
          emitOutBytes(fragBuf + <usize>load<i32>(meta + 8), load<i32>(meta + 12));
          return true;
        }
      }
    }
    // Return false unless onerror="continue"
    const flags = getNodeField(node, 7);
    return (flags & 2) != 0;
  }

  if (kind == NODE_CHOOSE) {
    let ch = getNodeField(node, 8);
    let matched = false;
    while (ch >= 0) {
      const ck = getNodeField(ch, 0);
      if (ck == NODE_WHEN && !matched) {
        if (evalTestExpr(getNodeField(ch, 1), getNodeField(ch, 2))) {
          matched = true;
          let inner = getNodeField(ch, 8);
          while (inner >= 0) {
            if (!evalNode(inner, depth + 1)) return false;
            inner = getNodeField(inner, 9);
          }
        }
      } else if (ck == NODE_OTHERWISE && !matched) {
        matched = true;
        let inner = getNodeField(ch, 8);
        while (inner >= 0) {
          if (!evalNode(inner, depth + 1)) return false;
          inner = getNodeField(inner, 9);
        }
      }
      ch = getNodeField(ch, 9);
    }
    return true;
  }

  if (kind == NODE_TRY) {
    let attemptNode = -1;
    let exceptNode = -1;
    let ch = getNodeField(node, 8);
    while (ch >= 0) {
      const ck = getNodeField(ch, 0);
      if (ck == NODE_ATTEMPT && attemptNode < 0) attemptNode = ch;
      else if (ck == NODE_EXCEPT && exceptNode < 0) exceptNode = ch;
      ch = getNodeField(ch, 9);
    }

    const savedOut = outLen;
    let ok = true;
    if (attemptNode >= 0) {
      let inner = getNodeField(attemptNode, 8);
      while (inner >= 0) {
        if (!evalNode(inner, depth + 1)) {
          ok = false;
          break;
        }
        inner = getNodeField(inner, 9);
      }
    }
    if (!ok) {
      // Roll back partial attempt output and render <esi:except>
      memory.fill(outBuf + <usize>savedOut, 0, <usize>(outLen - savedOut));
      if (exceptNode >= 0) {
        // Restore outLen via stitch helper? We reset manually using emitOutBytes from savedOut
        // Wait: outLen is global in buffers.ts; let's use rollbackOutLen!
        rollbackOut(savedOut);
        let inner = getNodeField(exceptNode, 8);
        while (inner >= 0) {
          evalNode(inner, depth + 1);
          inner = getNodeField(inner, 9);
        }
      } else {
        rollbackOut(savedOut);
      }
    }
    return true;
  }

  return true;
}

import { rollbackOut } from "./buffers";
