export const enum TokKind {
  Eof = 0,
  Ident,
  Str,
  Num,
  KwPackage,
  KwImport,
  KwAs,
  KwDefault,
  KwIf,
  KwContains,
  KwSome,
  KwIn,
  KwEvery,
  KwNot,
  KwWith,
  KwElse,
  KwTrue,
  KwFalse,
  KwNull,
  LParen,
  RParen,
  LBrace,
  RBrace,
  LBracket,
  RBracket,
  Dot,
  Comma,
  Semi,
  Colon,
  Assign,   // :=
  EqEq,     // ==
  Eq,       // =
  Neq,      // !=
  Lt,
  Le,
  Gt,
  Ge,
  Plus,
  Minus,
  Star,
  Slash,
  Pipe,     // |
  Amp,      // &
}

const MAX_TOKS: i32 = 1024;
const tokKinds = new StaticArray<i32>(MAX_TOKS);
const tokStarts = new StaticArray<i32>(MAX_TOKS);
const tokLens = new StaticArray<i32>(MAX_TOKS);
const tokHashes = new StaticArray<u64>(MAX_TOKS);

export function fnv64Slice(src: string, start: i32, len: i32): u64 {
  let h: u64 = 14695981039346656037;
  for (let i: i32 = 0; i < len; i++) {
    h = (h ^ (<u64>src.charCodeAt(start + i))) * 1099511628211;
  }
  return h;
}

function eqLiteral(src: string, start: i32, len: i32, kw: string): bool {
  if (len != kw.length) return false;
  for (let i: i32 = 0; i < len; i++) {
    if (src.charCodeAt(start + i) != kw.charCodeAt(i)) return false;
  }
  return true;
}

function classifyIdent(src: string, start: i32, len: i32): i32 {
  if (eqLiteral(src, start, len, "package")) return TokKind.KwPackage;
  if (eqLiteral(src, start, len, "import")) return TokKind.KwImport;
  if (eqLiteral(src, start, len, "as")) return TokKind.KwAs;
  if (eqLiteral(src, start, len, "default")) return TokKind.KwDefault;
  if (eqLiteral(src, start, len, "if")) return TokKind.KwIf;
  if (eqLiteral(src, start, len, "contains")) return TokKind.KwContains;
  if (eqLiteral(src, start, len, "some")) return TokKind.KwSome;
  if (eqLiteral(src, start, len, "in")) return TokKind.KwIn;
  if (eqLiteral(src, start, len, "every")) return TokKind.KwEvery;
  if (eqLiteral(src, start, len, "not")) return TokKind.KwNot;
  if (eqLiteral(src, start, len, "with")) return TokKind.KwWith;
  if (eqLiteral(src, start, len, "else")) return TokKind.KwElse;
  if (eqLiteral(src, start, len, "true")) return TokKind.KwTrue;
  if (eqLiteral(src, start, len, "false")) return TokKind.KwFalse;
  if (eqLiteral(src, start, len, "null")) return TokKind.KwNull;
  return TokKind.Ident;
}

@inline
function isIdentStart(c: i32): bool {
  return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95;
}

@inline
function isIdentCont(c: i32): bool {
  return isIdentStart(c) || (c >= 48 && c <= 57);
}

export function lexRego(src: string): i32 {
  let n: i32 = src.length;
  let i: i32 = 0;
  let cnt: i32 = 0;

  while (i < n && cnt < MAX_TOKS - 1) {
    let c: i32 = src.charCodeAt(i);
    if (c == 32 || c == 9 || c == 10 || c == 13) {
      i++;
      continue;
    }
    // '#' line comment
    if (c == 35) {
      while (i < n && src.charCodeAt(i) != 10) i++;
      continue;
    }

    let start: i32 = i;
    if (isIdentStart(c)) {
      while (i < n && isIdentCont(src.charCodeAt(i))) i++;
      let len: i32 = i - start;
      tokKinds[cnt] = classifyIdent(src, start, len);
      tokStarts[cnt] = start;
      tokLens[cnt] = len;
      tokHashes[cnt] = fnv64Slice(src, start, len);
      cnt++;
      continue;
    }

    if (c >= 48 && c <= 57) {
      while (i < n && ((src.charCodeAt(i) >= 48 && src.charCodeAt(i) <= 57) || src.charCodeAt(i) == 46)) i++;
      let len: i32 = i - start;
      tokKinds[cnt] = TokKind.Num;
      tokStarts[cnt] = start;
      tokLens[cnt] = len;
      tokHashes[cnt] = fnv64Slice(src, start, len);
      cnt++;
      continue;
    }

    if (c == 34 || c == 96) {
      let quote: i32 = c;
      i++;
      while (i < n && src.charCodeAt(i) != quote) {
        if (quote == 34 && src.charCodeAt(i) == 92 && i + 1 < n) i += 2;
        else i++;
      }
      if (i < n) i++;
      let len: i32 = i - start;
      tokKinds[cnt] = TokKind.Str;
      tokStarts[cnt] = start;
      tokLens[cnt] = len;
      tokHashes[cnt] = fnv64Slice(src, start, len);
      cnt++;
      continue;
    }

    let next: i32 = i + 1 < n ? src.charCodeAt(i + 1) : 0;
    let kind: i32 = -1;
    let step: i32 = 1;
    if (c == 58 && next == 61) { kind = TokKind.Assign; step = 2; }
    else if (c == 61 && next == 61) { kind = TokKind.EqEq; step = 2; }
    else if (c == 33 && next == 61) { kind = TokKind.Neq; step = 2; }
    else if (c == 60 && next == 61) { kind = TokKind.Le; step = 2; }
    else if (c == 62 && next == 61) { kind = TokKind.Ge; step = 2; }
    else if (c == 40) kind = TokKind.LParen;
    else if (c == 41) kind = TokKind.RParen;
    else if (c == 123) kind = TokKind.LBrace;
    else if (c == 125) kind = TokKind.RBrace;
    else if (c == 91) kind = TokKind.LBracket;
    else if (c == 93) kind = TokKind.RBracket;
    else if (c == 46) kind = TokKind.Dot;
    else if (c == 44) kind = TokKind.Comma;
    else if (c == 59) kind = TokKind.Semi;
    else if (c == 58) kind = TokKind.Colon;
    else if (c == 61) kind = TokKind.Eq;
    else if (c == 60) kind = TokKind.Lt;
    else if (c == 62) kind = TokKind.Gt;
    else if (c == 43) kind = TokKind.Plus;
    else if (c == 45) kind = TokKind.Minus;
    else if (c == 42) kind = TokKind.Star;
    else if (c == 47) kind = TokKind.Slash;
    else if (c == 124) kind = TokKind.Pipe;
    else if (c == 38) kind = TokKind.Amp;

    if (kind >= 0) {
      tokKinds[cnt] = kind;
      tokStarts[cnt] = start;
      tokLens[cnt] = step;
      tokHashes[cnt] = <u64>kind;
      cnt++;
      i += step;
    } else {
      i++;
    }
  }

  tokKinds[cnt] = TokKind.Eof;
  tokStarts[cnt] = n;
  tokLens[cnt] = 0;
  tokHashes[cnt] = 0;
  return cnt;
}

@inline export function getTokKind(i: i32): i32 { return tokKinds[i]; }
@inline export function getTokHash(i: i32): u64 { return tokHashes[i]; }
