// Lexical scanner for Lox (zero-allocation, token stored in module globals)

export const TOK_LEFT_PAREN: u8 = 0;
export const TOK_RIGHT_PAREN: u8 = 1;
export const TOK_LEFT_BRACE: u8 = 2;
export const TOK_RIGHT_BRACE: u8 = 3;
export const TOK_COMMA: u8 = 4;
export const TOK_DOT: u8 = 5;
export const TOK_MINUS: u8 = 6;
export const TOK_PLUS: u8 = 7;
export const TOK_SEMICOLON: u8 = 8;
export const TOK_SLASH: u8 = 9;
export const TOK_STAR: u8 = 10;

export const TOK_BANG: u8 = 11;
export const TOK_BANG_EQUAL: u8 = 12;
export const TOK_EQUAL: u8 = 13;
export const TOK_EQUAL_EQUAL: u8 = 14;
export const TOK_GREATER: u8 = 15;
export const TOK_GREATER_EQUAL: u8 = 16;
export const TOK_LESS: u8 = 17;
export const TOK_LESS_EQUAL: u8 = 18;

export const TOK_IDENTIFIER: u8 = 19;
export const TOK_STRING: u8 = 20;
export const TOK_NUMBER: u8 = 21;

export const TOK_AND: u8 = 22;
export const TOK_CLASS: u8 = 23;
export const TOK_ELSE: u8 = 24;
export const TOK_FALSE: u8 = 25;
export const TOK_FOR: u8 = 26;
export const TOK_FUN: u8 = 27;
export const TOK_IF: u8 = 28;
export const TOK_NIL: u8 = 29;
export const TOK_OR: u8 = 30;
export const TOK_PRINT: u8 = 31;
export const TOK_RETURN: u8 = 32;
export const TOK_SUPER: u8 = 33;
export const TOK_THIS: u8 = 34;
export const TOK_TRUE: u8 = 35;
export const TOK_VAR: u8 = 36;
export const TOK_WHILE: u8 = 37;

export const TOK_ERROR: u8 = 38;
export const TOK_EOF: u8 = 39;

export let srcStr: string = "";
let srcLen: i32 = 0;
let startIdx: i32 = 0;
let curIdx: i32 = 0;
let curLine: i32 = 1;

export let scanTokType: u8 = TOK_EOF;
export let scanTokStart: i32 = 0;
export let scanTokLen: i32 = 0;
export let scanTokLine: i32 = 1;

export function initScanner(source: string): void {
  srcStr = source;
  srcLen = source.length;
  startIdx = 0;
  curIdx = 0;
  curLine = 1;
}

@inline
function isAtEnd(): bool {
  return curIdx >= srcLen;
}

@inline
function peek(): i32 {
  if (curIdx >= srcLen) return 0;
  return srcStr.charCodeAt(curIdx);
}

@inline
function peekNext(): i32 {
  if (curIdx + 1 >= srcLen) return 0;
  return srcStr.charCodeAt(curIdx + 1);
}

@inline
function advanceChar(): i32 {
  const c = srcStr.charCodeAt(curIdx);
  curIdx++;
  return c;
}

@inline
function matchChar(expected: i32): bool {
  if (isAtEnd()) return false;
  if (srcStr.charCodeAt(curIdx) != expected) return false;
  curIdx++;
  return true;
}

@inline
function isDigit(c: i32): bool {
  return c >= 48 && c <= 57;
}

@inline
function isAlpha(c: i32): bool {
  return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95;
}

function skipWhitespace(): void {
  while (true) {
    const c = peek();
    if (c == 32 || c == 13 || c == 9) {
      advanceChar();
    } else if (c == 10) {
      curLine++;
      advanceChar();
    } else if (c == 47 && peekNext() == 47) {
      while (peek() != 10 && !isAtEnd()) {
        advanceChar();
      }
    } else {
      return;
    }
  }
}

function makeTok(t: u8): void {
  scanTokType = t;
  scanTokStart = startIdx;
  scanTokLen = curIdx - startIdx;
  scanTokLine = curLine;
}

function checkKeyword(offset: i32, rest: string, t: u8): u8 {
  const total = offset + rest.length;
  if (curIdx - startIdx != total) return TOK_IDENTIFIER;
  for (let i: i32 = 0; i < rest.length; i++) {
    if (srcStr.charCodeAt(startIdx + offset + i) != rest.charCodeAt(i)) {
      return TOK_IDENTIFIER;
    }
  }
  return t;
}

function identifierType(): u8 {
  const c0 = srcStr.charCodeAt(startIdx);
  if (c0 == 97) return checkKeyword(1, "nd", TOK_AND);
  if (c0 == 99) return checkKeyword(1, "lass", TOK_CLASS);
  if (c0 == 101) return checkKeyword(1, "lse", TOK_ELSE);
  if (c0 == 102) {
    if (curIdx - startIdx > 1) {
      const c1 = srcStr.charCodeAt(startIdx + 1);
      if (c1 == 97) return checkKeyword(2, "lse", TOK_FALSE);
      if (c1 == 111) return checkKeyword(2, "r", TOK_FOR);
      if (c1 == 117) return checkKeyword(2, "n", TOK_FUN);
    }
    return TOK_IDENTIFIER;
  }
  if (c0 == 105) return checkKeyword(1, "f", TOK_IF);
  if (c0 == 110) return checkKeyword(1, "il", TOK_NIL);
  if (c0 == 111) return checkKeyword(1, "r", TOK_OR);
  if (c0 == 112) return checkKeyword(1, "rint", TOK_PRINT);
  if (c0 == 114) return checkKeyword(1, "eturn", TOK_RETURN);
  if (c0 == 115) return checkKeyword(1, "uper", TOK_SUPER);
  if (c0 == 116) {
    if (curIdx - startIdx > 1) {
      const c1 = srcStr.charCodeAt(startIdx + 1);
      if (c1 == 104) return checkKeyword(2, "is", TOK_THIS);
      if (c1 == 114) return checkKeyword(2, "ue", TOK_TRUE);
    }
    return TOK_IDENTIFIER;
  }
  if (c0 == 118) return checkKeyword(1, "ar", TOK_VAR);
  if (c0 == 119) return checkKeyword(1, "hile", TOK_WHILE);
  return TOK_IDENTIFIER;
}

export function scanToken(): void {
  skipWhitespace();
  startIdx = curIdx;
  if (isAtEnd()) {
    makeTok(TOK_EOF);
    return;
  }

  const c = advanceChar();
  if (isAlpha(c)) {
    while (isAlpha(peek()) || isDigit(peek())) advanceChar();
    makeTok(identifierType());
    return;
  }
  if (isDigit(c)) {
    while (isDigit(peek())) advanceChar();
    if (peek() == 46 && isDigit(peekNext())) {
      advanceChar();
      while (isDigit(peek())) advanceChar();
    }
    makeTok(TOK_NUMBER);
    return;
  }

  if (c == 40) { makeTok(TOK_LEFT_PAREN); return; }
  if (c == 41) { makeTok(TOK_RIGHT_PAREN); return; }
  if (c == 123) { makeTok(TOK_LEFT_BRACE); return; }
  if (c == 125) { makeTok(TOK_RIGHT_BRACE); return; }
  if (c == 59) { makeTok(TOK_SEMICOLON); return; }
  if (c == 44) { makeTok(TOK_COMMA); return; }
  if (c == 46) { makeTok(TOK_DOT); return; }
  if (c == 45) { makeTok(TOK_MINUS); return; }
  if (c == 43) { makeTok(TOK_PLUS); return; }
  if (c == 47) { makeTok(TOK_SLASH); return; }
  if (c == 42) { makeTok(TOK_STAR); return; }
  if (c == 33) { makeTok(matchChar(61) ? TOK_BANG_EQUAL : TOK_BANG); return; }
  if (c == 61) { makeTok(matchChar(61) ? TOK_EQUAL_EQUAL : TOK_EQUAL); return; }
  if (c == 62) { makeTok(matchChar(61) ? TOK_GREATER_EQUAL : TOK_GREATER); return; }
  if (c == 60) { makeTok(matchChar(61) ? TOK_LESS_EQUAL : TOK_LESS); return; }
  if (c == 34) {
    while (peek() != 34 && !isAtEnd()) {
      if (peek() == 10) curLine++;
      advanceChar();
    }
    if (isAtEnd()) {
      makeTok(TOK_ERROR);
      return;
    }
    advanceChar();
    makeTok(TOK_STRING);
    return;
  }
  makeTok(TOK_ERROR);
}
