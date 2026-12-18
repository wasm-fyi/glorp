export const MAX_SRC: i32 = 4096;
export const MAX_UNESCAPED: i32 = 4096;
export const MAX_TOKENS: i32 = 512;

export const srcBufPtr: usize = memory.data(4096);
export const strArenaPtr: usize = memory.data(4096);
// Token layout (12 bytes): kind (u8), pad (u8), pad (u16), off (u32), len (u32)
const tokBufPtr: usize = memory.data(512 * 12);

export const TOK_EOF: u8 = 0;
export const TOK_ATOM: u8 = 1;
export const TOK_QSTRING: u8 = 2;
export const TOK_DLITERAL: u8 = 3;
export const TOK_DOT: u8 = 4;
export const TOK_AT: u8 = 5;
export const TOK_LANGLE: u8 = 6;
export const TOK_RANGLE: u8 = 7;
export const TOK_COMMA: u8 = 8;
export const TOK_COLON: u8 = 9;
export const TOK_SEMI: u8 = 10;

export let gTokCount: i32 = 0;
export let gArenaLen: i32 = 0;
export let gCommentCount: i32 = 0;
export let gMaxCommentDepth: i32 = 0;

@inline function isWsp(c: u8): bool {
  return c == 0x20 || c == 0x09;
}

@inline function isAtext(c: u8): bool {
  if ((c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
    return true;
  }
  // RFC 5322 atext specials: ! # $ % & ' * + - / = ? ^ _ ` { | } ~
  return (
    c == 0x21 || c == 0x23 || c == 0x24 || c == 0x25 || c == 0x26 || c == 0x27 ||
    c == 0x2A || c == 0x2B || c == 0x2D || c == 0x2F || c == 0x3D || c == 0x3F ||
    c == 0x5E || c == 0x5F || c == 0x60 || c == 0x7B || c == 0x7C || c == 0x7D ||
    c == 0x7E || c >= 0x80
  );
}

function pushTok(kind: u8, off: u32, len: u32): bool {
  if (gTokCount >= MAX_TOKENS) return false;
  const p = tokBufPtr + <usize>(gTokCount * 12);
  store<u8>(p, kind);
  store<u32>(p + 4, off);
  store<u32>(p + 8, len);
  gTokCount += 1;
  return true;
}

@inline export function tokKind(idx: i32): u8 {
  if (idx >= gTokCount) return TOK_EOF;
  return load<u8>(tokBufPtr + <usize>(idx * 12));
}

@inline export function tokOff(idx: i32): u32 {
  return load<u32>(tokBufPtr + <usize>(idx * 12 + 4));
}

@inline export function tokLen(idx: i32): u32 {
  return load<u32>(tokBufPtr + <usize>(idx * 12 + 8));
}

export function arenaWriteByte(b: u8): bool {
  if (gArenaLen >= MAX_UNESCAPED) return false;
  store<u8>(strArenaPtr + <usize>gArenaLen, b);
  gArenaLen += 1;
  return true;
}

export function arenaReset(): void {
  gArenaLen = 0;
}

export function loadSourceUnfolded(s: string): i32 {
  // Unfold CRLF + WSP / LF + WSP into srcBufPtr
  let outLen: i32 = 0;
  let i: i32 = 0;
  const n = s.length;
  while (i < n) {
    const ch = <u8>s.charCodeAt(i);
    if (ch == 0x0D && i + 2 < n && <u8>s.charCodeAt(i + 1) == 0x0A && isWsp(<u8>s.charCodeAt(i + 2))) {
      i += 2; // fold CRLF+WSP -> keep WSP
      continue;
    }
    if (ch == 0x0A && i + 1 < n && isWsp(<u8>s.charCodeAt(i + 1))) {
      i += 1; // fold LF+WSP -> keep WSP
      continue;
    }
    if (outLen >= MAX_SRC) return -1;
    store<u8>(srcBufPtr + <usize>outLen, ch);
    outLen += 1;
    i += 1;
  }
  return outLen;
}

// Skip CFWS (whitespace and nested comments) starting at `pos` up to `limit`
function skipCFWS(pos: i32, limit: i32): i32 {
  let p = pos;
  while (p < limit) {
    const c = load<u8>(srcBufPtr + <usize>p);
    if (isWsp(c) || c == 0x0A || c == 0x0D) {
      p += 1;
      continue;
    }
    if (c == 0x28) { // '(' start nested comment
      let depth: i32 = 1;
      gCommentCount += 1;
      if (depth > gMaxCommentDepth) gMaxCommentDepth = depth;
      p += 1;
      while (p < limit && depth > 0) {
        const cc = load<u8>(srcBufPtr + <usize>p);
        if (cc == 0x5C) { // '\' quoted-pair inside comment
          p += 2;
          if (p > limit) return -1;
        } else if (cc == 0x28) { // '('
          depth += 1;
          gCommentCount += 1;
          if (depth > gMaxCommentDepth) gMaxCommentDepth = depth;
          p += 1;
        } else if (cc == 0x29) { // ')'
          depth -= 1;
          p += 1;
        } else {
          p += 1;
        }
      }
      if (depth != 0) return -1; // unclosed comment
      continue;
    }
    break;
  }
  return p;
}

export function tokenizeAddrRange(start: i32, limit: i32): bool {
  gTokCount = 0;
  gCommentCount = 0;
  gMaxCommentDepth = 0;
  let p = start;

  while (p < limit) {
    p = skipCFWS(p, limit);
    if (p < 0) return false;
    if (p >= limit) break;

    const c = load<u8>(srcBufPtr + <usize>p);
    if (c == 0x2E) { pushTok(TOK_DOT, <u32>p, 1); p += 1; }
    else if (c == 0x40) { pushTok(TOK_AT, <u32>p, 1); p += 1; }
    else if (c == 0x3C) { pushTok(TOK_LANGLE, <u32>p, 1); p += 1; }
    else if (c == 0x3E) { pushTok(TOK_RANGLE, <u32>p, 1); p += 1; }
    else if (c == 0x2C) { pushTok(TOK_COMMA, <u32>p, 1); p += 1; }
    else if (c == 0x3A) { pushTok(TOK_COLON, <u32>p, 1); p += 1; }
    else if (c == 0x3B) { pushTok(TOK_SEMI, <u32>p, 1); p += 1; }
    else if (c == 0x22) { // '"' quoted-string with quoted-pair unescaping
      p += 1;
      const outStart: u32 = <u32>gArenaLen;
      let closed = false;
      while (p < limit) {
        const qc = load<u8>(srcBufPtr + <usize>p);
        if (qc == 0x22) {
          closed = true;
          p += 1;
          break;
        }
        if (qc == 0x5C) { // '\' quoted-pair
          if (p + 1 >= limit) return false;
          const esc = load<u8>(srcBufPtr + <usize>(p + 1));
          if (!arenaWriteByte(esc)) return false;
          p += 2;
        } else {
          if (!arenaWriteByte(qc)) return false;
          p += 1;
        }
      }
      if (!closed) return false;
      if (!pushTok(TOK_QSTRING, outStart, <u32>gArenaLen - outStart)) return false;
    } else if (c == 0x5B) { // '[' domain-literal ']'
      p += 1;
      const outStart: u32 = <u32>gArenaLen;
      if (!arenaWriteByte(0x5B)) return false;
      let closed = false;
      while (p < limit) {
        const dc = load<u8>(srcBufPtr + <usize>p);
        if (dc == 0x5D) {
          closed = true;
          p += 1;
          break;
        }
        if (dc == 0x5B) return false; // unescaped '[' forbidden in domain-literal
        if (dc == 0x5C) {
          if (p + 1 >= limit) return false;
          if (!arenaWriteByte(load<u8>(srcBufPtr + <usize>(p + 1)))) return false;
          p += 2;
        } else if (!isWsp(dc) && dc != 0x0A && dc != 0x0D) {
          if (!arenaWriteByte(dc)) return false;
          p += 1;
        } else {
          p += 1;
        }
      }
      if (!closed) return false;
      if (!arenaWriteByte(0x5D)) return false;
      if (!pushTok(TOK_DLITERAL, outStart, <u32>gArenaLen - outStart)) return false;
    } else if (isAtext(c)) {
      const outStart: u32 = <u32>gArenaLen;
      while (p < limit && isAtext(load<u8>(srcBufPtr + <usize>p))) {
        if (!arenaWriteByte(load<u8>(srcBufPtr + <usize>p))) return false;
        p += 1;
      }
      if (!pushTok(TOK_ATOM, outStart, <u32>gArenaLen - outStart)) return false;
    } else {
      return false; // invalid character outside quotes/comments
    }
  }

  return pushTok(TOK_EOF, 0, 0);
}
