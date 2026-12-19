// Jsonnet lexer backed by static linear memory buffers (zero heap allocation leaks)

export const TK_EOF: i32 = 0;
export const TK_IDENT: i32 = 1;
export const TK_NUMBER: i32 = 2;
export const TK_STRING: i32 = 3;
export const TK_TRUE: i32 = 4;
export const TK_FALSE: i32 = 5;
export const TK_NULL: i32 = 6;
export const TK_LOCAL: i32 = 7;
export const TK_FUNCTION: i32 = 8;
export const TK_IF: i32 = 9;
export const TK_THEN: i32 = 10;
export const TK_ELSE: i32 = 11;
export const TK_FOR: i32 = 12;
export const TK_IN: i32 = 13;
export const TK_SELF: i32 = 14;
export const TK_SUPER: i32 = 15;
export const TK_ASSERT: i32 = 16;
export const TK_ERROR: i32 = 17;
export const TK_IMPORT: i32 = 18;
export const TK_IMPORTSTR: i32 = 19;
export const TK_TAILSTRICT: i32 = 20;

export const TK_LBRACE: i32 = 30;
export const TK_RBRACE: i32 = 31;
export const TK_LBRACKET: i32 = 32;
export const TK_RBRACKET: i32 = 33;
export const TK_LPAREN: i32 = 34;
export const TK_RPAREN: i32 = 35;
export const TK_COMMA: i32 = 36;
export const TK_SEMI: i32 = 37;
export const TK_DOT: i32 = 38;
export const TK_DOLLAR: i32 = 39;

export const TK_COLON: i32 = 40;
export const TK_COLON2: i32 = 41;
export const TK_COLON3: i32 = 42;
export const TK_PLUS_COLON: i32 = 43;
export const TK_PLUS_COLON2: i32 = 44;
export const TK_PLUS_COLON3: i32 = 45;
export const TK_EQ: i32 = 46;
export const TK_EQEQ: i32 = 47;
export const TK_NEQ: i32 = 48;
export const TK_LT: i32 = 49;
export const TK_LE: i32 = 50;
export const TK_GT: i32 = 51;
export const TK_GE: i32 = 52;
export const TK_AND: i32 = 53;
export const TK_OR: i32 = 54;
export const TK_BITAND: i32 = 55;
export const TK_BITOR: i32 = 56;
export const TK_BITXOR: i32 = 57;
export const TK_SHL: i32 = 58;
export const TK_SHR: i32 = 59;
export const TK_PLUS: i32 = 60;
export const TK_MINUS: i32 = 61;
export const TK_MUL: i32 = 62;
export const TK_DIV: i32 = 63;
export const TK_MOD: i32 = 64;
export const TK_BANG: i32 = 65;
export const TK_TILDE: i32 = 66;

const MAX_TOKENS: i32 = 2048;
// Static token arrays: kind[2048] + hash[2048]
const tokKindsBuf: usize = memory.data(2048 * 4);
const tokHashesBuf: usize = memory.data(2048 * 4);
const srcBytesBuf: usize = memory.data(8192);

export let numTokens: i32 = 0;

@inline
export function getTokKind(idx: i32): i32 {
  if (idx < 0 || idx >= numTokens) return TK_EOF;
  return load<i32>(tokKindsBuf + (<usize>idx << 2));
}

@inline
export function getTokHash(idx: i32): i32 {
  if (idx < 0 || idx >= numTokens) return 0;
  return load<i32>(tokHashesBuf + (<usize>idx << 2));
}

@inline
function emitTok(kind: i32, hash: i32): void {
  if (numTokens < MAX_TOKENS) {
    store<i32>(tokKindsBuf + (<usize>numTokens << 2), kind);
    store<i32>(tokHashesBuf + (<usize>numTokens << 2), hash);
    numTokens += 1;
  }
}

@inline
function isWs(c: i32): bool {
  return c == 32 || c == 9 || c == 10 || c == 13;
}

@inline
function isDigit(c: i32): bool {
  return c >= 48 && c <= 57;
}

@inline
function isIdStart(c: i32): bool {
  return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95;
}

@inline
function isIdPart(c: i32): bool {
  return isIdStart(c) || isDigit(c);
}

function matchWord(start: i32, len: i32, target: string): bool {
  if (len != target.length) return false;
  for (let i: i32 = 0; i < len; i++) {
    if (<i32>load<u8>(srcBytesBuf + <usize>(start + i)) != target.charCodeAt(i)) {
      return false;
    }
  }
  return true;
}

function classifyIdent(start: i32, len: i32): i32 {
  if (matchWord(start, len, "true")) return TK_TRUE;
  if (matchWord(start, len, "false")) return TK_FALSE;
  if (matchWord(start, len, "null")) return TK_NULL;
  if (matchWord(start, len, "local")) return TK_LOCAL;
  if (matchWord(start, len, "function")) return TK_FUNCTION;
  if (matchWord(start, len, "if")) return TK_IF;
  if (matchWord(start, len, "then")) return TK_THEN;
  if (matchWord(start, len, "else")) return TK_ELSE;
  if (matchWord(start, len, "for")) return TK_FOR;
  if (matchWord(start, len, "in")) return TK_IN;
  if (matchWord(start, len, "self")) return TK_SELF;
  if (matchWord(start, len, "super")) return TK_SUPER;
  if (matchWord(start, len, "assert")) return TK_ASSERT;
  if (matchWord(start, len, "error")) return TK_ERROR;
  if (matchWord(start, len, "import")) return TK_IMPORT;
  if (matchWord(start, len, "importstr")) return TK_IMPORTSTR;
  if (matchWord(start, len, "tailstrict")) return TK_TAILSTRICT;
  return TK_IDENT;
}

export function lexJsonnet(src: string): i32 {
  numTokens = 0;
  let len = src.length;
  if (len > 8191) len = 8191;
  for (let k: i32 = 0; k < len; k++) {
    store<u8>(srcBytesBuf + <usize>k, <u8>(src.charCodeAt(k) & 0xFF));
  }

  let i: i32 = 0;
  while (i < len) {
    let c = <i32>load<u8>(srcBytesBuf + <usize>i);
    if (isWs(c)) {
      i++;
      continue;
    }
    // Line comments: // or #
    if (c == 35 || (c == 47 && i + 1 < len && <i32>load<u8>(srcBytesBuf + <usize>(i + 1)) == 47)) {
      while (i < len && <i32>load<u8>(srcBytesBuf + <usize>i) != 10) i++;
      continue;
    }
    // Block comment /* ... */
    if (c == 47 && i + 1 < len && <i32>load<u8>(srcBytesBuf + <usize>(i + 1)) == 42) {
      i += 2;
      while (i + 1 < len) {
        if (<i32>load<u8>(srcBytesBuf + <usize>i) == 42 && <i32>load<u8>(srcBytesBuf + <usize>(i + 1)) == 47) {
          i += 2;
          break;
        }
        i++;
      }
      continue;
    }

    // Text block ||| ... |||
    if (c == 124 && i + 2 < len && <i32>load<u8>(srcBytesBuf + <usize>(i + 1)) == 124 && <i32>load<u8>(srcBytesBuf + <usize>(i + 2)) == 124) {
      i += 3;
      let h: i32 = <i32>0x811c9dc5;
      while (i + 2 < len) {
        if (<i32>load<u8>(srcBytesBuf + <usize>i) == 124 && <i32>load<u8>(srcBytesBuf + <usize>(i + 1)) == 124 && <i32>load<u8>(srcBytesBuf + <usize>(i + 2)) == 124) {
          i += 3;
          break;
        }
        h = (h ^ <i32>load<u8>(srcBytesBuf + <usize>i)) * 16777619;
        i++;
      }
      emitTok(TK_STRING, h);
      continue;
    }

    // Verbatim string @"..." or @'...'
    if (c == 64 && i + 1 < len && (<i32>load<u8>(srcBytesBuf + <usize>(i + 1)) == 34 || <i32>load<u8>(srcBytesBuf + <usize>(i + 1)) == 39)) {
      let q = <i32>load<u8>(srcBytesBuf + <usize>(i + 1));
      i += 2;
      let h: i32 = <i32>0x811c9dc5;
      while (i < len) {
        let ch = <i32>load<u8>(srcBytesBuf + <usize>i);
        i++;
        if (ch == q) {
          if (i < len && <i32>load<u8>(srcBytesBuf + <usize>i) == q) {
            h = (h ^ ch) * 16777619;
            i++;
            continue;
          }
          break;
        }
        h = (h ^ ch) * 16777619;
      }
      emitTok(TK_STRING, h);
      continue;
    }

    // Quoted string "..." or '...'
    if (c == 34 || c == 39) {
      let q = c;
      i++;
      let h: i32 = <i32>0x811c9dc5;
      while (i < len) {
        let ch = <i32>load<u8>(srcBytesBuf + <usize>i);
        i++;
        if (ch == q) break;
        if (ch == 92 && i < len) {
          let esc = <i32>load<u8>(srcBytesBuf + <usize>i);
          i++;
          h = (h ^ esc) * 16777619;
        } else {
          h = (h ^ ch) * 16777619;
        }
      }
      emitTok(TK_STRING, h);
      continue;
    }

    // Numbers
    if (isDigit(c)) {
      let h: i32 = <i32>0x811c9dc5;
      while (i < len) {
        let nc = <i32>load<u8>(srcBytesBuf + <usize>i);
        if (isDigit(nc) || nc == 46 || nc == 101 || nc == 69) {
          h = (h ^ nc) * 16777619;
          i++;
        } else {
          break;
        }
      }
      emitTok(TK_NUMBER, h);
      continue;
    }

    // Identifiers / Keywords
    if (isIdStart(c)) {
      let start = i;
      let h: i32 = <i32>0x811c9dc5;
      while (i < len && isIdPart(<i32>load<u8>(srcBytesBuf + <usize>i))) {
        h = (h ^ <i32>load<u8>(srcBytesBuf + <usize>i)) * 16777619;
        i++;
      }
      let kind = classifyIdent(start, i - start);
      emitTok(kind, h);
      continue;
    }

    // Multi-char operators: +:::, +::, +:, :::, ::, :, ==, !=, <=, >=, &&, ||, <<, >>
    let c1: i32 = (i + 1 < len) ? <i32>load<u8>(srcBytesBuf + <usize>(i + 1)) : 0;
    let c2: i32 = (i + 2 < len) ? <i32>load<u8>(srcBytesBuf + <usize>(i + 2)) : 0;
    let c3: i32 = (i + 3 < len) ? <i32>load<u8>(srcBytesBuf + <usize>(i + 3)) : 0;

    if (c == 43 && c1 == 58) {
      if (c2 == 58 && c3 == 58) { emitTok(TK_PLUS_COLON3, 45); i += 4; continue; }
      if (c2 == 58) { emitTok(TK_PLUS_COLON2, 44); i += 3; continue; }
      emitTok(TK_PLUS_COLON, 43); i += 2; continue;
    }
    if (c == 58) {
      if (c1 == 58 && c2 == 58) { emitTok(TK_COLON3, 42); i += 3; continue; }
      if (c1 == 58) { emitTok(TK_COLON2, 41); i += 2; continue; }
      emitTok(TK_COLON, 40); i += 1; continue;
    }
    if (c == 61 && c1 == 61) { emitTok(TK_EQEQ, 47); i += 2; continue; }
    if (c == 33 && c1 == 61) { emitTok(TK_NEQ, 48); i += 2; continue; }
    if (c == 60 && c1 == 61) { emitTok(TK_LE, 50); i += 2; continue; }
    if (c == 62 && c1 == 61) { emitTok(TK_GE, 52); i += 2; continue; }
    if (c == 38 && c1 == 38) { emitTok(TK_AND, 53); i += 2; continue; }
    if (c == 124 && c1 == 124) { emitTok(TK_OR, 54); i += 2; continue; }
    if (c == 60 && c1 == 60) { emitTok(TK_SHL, 58); i += 2; continue; }
    if (c == 62 && c1 == 62) { emitTok(TK_SHR, 59); i += 2; continue; }

    // Single-char tokens
    i++;
    if (c == 123) { emitTok(TK_LBRACE, 30); continue; }
    if (c == 125) { emitTok(TK_RBRACE, 31); continue; }
    if (c == 91) { emitTok(TK_LBRACKET, 32); continue; }
    if (c == 93) { emitTok(TK_RBRACKET, 33); continue; }
    if (c == 40) { emitTok(TK_LPAREN, 34); continue; }
    if (c == 41) { emitTok(TK_RPAREN, 35); continue; }
    if (c == 44) { emitTok(TK_COMMA, 36); continue; }
    if (c == 59) { emitTok(TK_SEMI, 37); continue; }
    if (c == 46) { emitTok(TK_DOT, 38); continue; }
    if (c == 36) { emitTok(TK_DOLLAR, 39); continue; }
    if (c == 61) { emitTok(TK_EQ, 46); continue; }
    if (c == 60) { emitTok(TK_LT, 49); continue; }
    if (c == 62) { emitTok(TK_GT, 51); continue; }
    if (c == 38) { emitTok(TK_BITAND, 55); continue; }
    if (c == 124) { emitTok(TK_BITOR, 56); continue; }
    if (c == 94) { emitTok(TK_BITXOR, 57); continue; }
    if (c == 43) { emitTok(TK_PLUS, 60); continue; }
    if (c == 45) { emitTok(TK_MINUS, 61); continue; }
    if (c == 42) { emitTok(TK_MUL, 62); continue; }
    if (c == 47) { emitTok(TK_DIV, 63); continue; }
    if (c == 37) { emitTok(TK_MOD, 64); continue; }
    if (c == 33) { emitTok(TK_BANG, 65); continue; }
    if (c == 126) { emitTok(TK_TILDE, 66); continue; }
  }

  emitTok(TK_EOF, 0);
  return numTokens;
}
