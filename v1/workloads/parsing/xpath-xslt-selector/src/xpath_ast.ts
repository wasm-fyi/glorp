// Complete XPath 1.0 Lexer & Recursive-Descent AST Parser into static arena.
import {
  QUERY_BUF,
  allocAst,
  setAstExtra,
  setAstNext,
  setAstC,
  setAstNum,
  poolAppendSlice,
  sliceEqLit,
} from "./arena";

// ---- XPath Axis Constants ----
export const AX_CHILD: i32 = 0;
export const AX_DESCENDANT: i32 = 1;
export const AX_DESCENDANT_OR_SELF: i32 = 2;
export const AX_PARENT: i32 = 3;
export const AX_ANCESTOR: i32 = 4;
export const AX_ANCESTOR_OR_SELF: i32 = 5;
export const AX_FOLLOWING_SIBLING: i32 = 6;
export const AX_PRECEDING_SIBLING: i32 = 7;
export const AX_FOLLOWING: i32 = 8;
export const AX_PRECEDING: i32 = 9;
export const AX_ATTRIBUTE: i32 = 10;
export const AX_SELF: i32 = 11;
export const AX_NAMESPACE: i32 = 12;

// ---- NodeTest Constants ----
export const NT_ANY: i32 = 0;       // *
export const NT_NAME: i32 = 1;      // local or prefix:local
export const NT_NS_ANY: i32 = 2;    // prefix:*
export const NT_NODE: i32 = 3;      // node()
export const NT_TEXT: i32 = 4;      // text()
export const NT_COMMENT: i32 = 5;   // comment()
export const NT_PI: i32 = 6;        // processing-instruction()

// ---- AST Node Kinds ----
export const EX_PATH: i32 = 1;       // a=isAbsolute(0/1), b=firstStepId
export const EX_STEP: i32 = 2;       // a=axis, b=nodeTestKind, c=firstPredId, d=preOff, e=preLen, f=locOff/len packed? -> we store preOff in c? Wait: see layout below!
// For EX_STEP:
//   a = axis
//   b = nodeTestKind
//   c = firstPredId (-1 if none)
//   d = preOff (in TEXT_POOL, -1 if none) | (preLen << 20)? No, TEXT_POOL <= 131072 (17 bits), so:
//   Let's pack (off & 0x3ffff) | (len << 18) for pre in d, and (off & 0x3ffff) | (len << 18) for loc in e!
//   That cleanly supports offsets up to 262143 and lengths up to 8191!
export const EX_OR: i32 = 3;
export const EX_AND: i32 = 4;
export const EX_EQ: i32 = 5;
export const EX_NEQ: i32 = 6;
export const EX_LT: i32 = 7;
export const EX_LE: i32 = 8;
export const EX_GT: i32 = 9;
export const EX_GE: i32 = 10;
export const EX_ADD: i32 = 11;
export const EX_SUB: i32 = 12;
export const EX_MUL: i32 = 13;
export const EX_DIV: i32 = 14;
export const EX_MOD: i32 = 15;
export const EX_NEG: i32 = 16;
export const EX_UNION: i32 = 17;
export const EX_FILTER: i32 = 18;    // a=primaryExpr, b=firstPredId, c=tailStepsHead (-1 if none)
export const EX_LITERAL: i32 = 19;   // a=poolOff, b=len
export const EX_NUMBER: i32 = 20;    // AST_NUMS[id] = f64
export const EX_FUNC: i32 = 21;      // a=funcId, b=firstArgId, c=argCount

// ---- Built-in XPath 1.0 Function IDs ----
export const FN_POSITION: i32 = 1;
export const FN_LAST: i32 = 2;
export const FN_COUNT: i32 = 3;
export const FN_NAME: i32 = 4;
export const FN_LOCAL_NAME: i32 = 5;
export const FN_NAMESPACE_URI: i32 = 6;
export const FN_STRING: i32 = 7;
export const FN_CONCAT: i32 = 8;
export const FN_STARTS_WITH: i32 = 9;
export const FN_CONTAINS: i32 = 10;
export const FN_SUBSTRING: i32 = 11;
export const FN_STRING_LENGTH: i32 = 12;
export const FN_NORMALIZE_SPACE: i32 = 13;
export const FN_BOOLEAN: i32 = 14;
export const FN_NOT: i32 = 15;
export const FN_TRUE: i32 = 16;
export const FN_FALSE: i32 = 17;
export const FN_NUMBER: i32 = 18;
export const FN_SUM: i32 = 19;
export const FN_FLOOR: i32 = 20;
export const FN_CEILING: i32 = 21;
export const FN_ROUND: i32 = 22;

@inline export function packSpan(off: i32, len: i32): i32 {
  if (off < 0 || len <= 0) return -1;
  return (off & 0x3ffff) | (len << 18);
}

@inline export function unpackOff(packed: i32): i32 {
  if (packed < 0) return -1;
  return packed & 0x3ffff;
}

@inline export function unpackLen(packed: i32): i32 {
  if (packed < 0) return 0;
  return (packed >>> 18) & 0x1fff;
}

// ---- Lexer State ----
let qLen: i32 = 0;
let qPos: i32 = 0;

function skipWs(): void {
  while (qPos < qLen) {
    const c = load<u8>(QUERY_BUF + <usize>qPos);
    if (c == 32 || c == 9 || c == 10 || c == 13) qPos += 1;
    else break;
  }
}

@inline function peekChar(off: i32 = 0): i32 {
  const i = qPos + off;
  if (i >= qLen) return -1;
  return <i32>load<u8>(QUERY_BUF + <usize>i);
}

@inline function isIdentStart(c: i32): bool {
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
}

@inline function isIdentChar(c: i32): bool {
  return isIdentStart(c) || (c >= 48 && c <= 57) || c == 45 || c == 46;
}

function peekWord(word: string): bool {
  skipWs();
  const n = word.length;
  if (qPos + n > qLen) return false;
  if (!sliceEqLit(QUERY_BUF, qPos, n, word)) return false;
  if (qPos + n < qLen && isIdentChar(<i32>load<u8>(QUERY_BUF + <usize>(qPos + n)))) return false;
  return true;
}

function consumeWord(word: string): bool {
  if (peekWord(word)) {
    qPos += word.length;
    return true;
  }
  return false;
}

function matchTwo(a: i32, b: i32): bool {
  skipWs();
  if (peekChar(0) == a && peekChar(1) == b) {
    qPos += 2;
    return true;
  }
  return false;
}

function matchOne(a: i32): bool {
  skipWs();
  if (peekChar(0) == a) {
    qPos += 1;
    return true;
  }
  return false;
}

function lookupAxis(start: i32, len: i32): i32 {
  if (sliceEqLit(QUERY_BUF, start, len, "child")) return AX_CHILD;
  if (sliceEqLit(QUERY_BUF, start, len, "descendant")) return AX_DESCENDANT;
  if (sliceEqLit(QUERY_BUF, start, len, "descendant-or-self")) return AX_DESCENDANT_OR_SELF;
  if (sliceEqLit(QUERY_BUF, start, len, "parent")) return AX_PARENT;
  if (sliceEqLit(QUERY_BUF, start, len, "ancestor")) return AX_ANCESTOR;
  if (sliceEqLit(QUERY_BUF, start, len, "ancestor-or-self")) return AX_ANCESTOR_OR_SELF;
  if (sliceEqLit(QUERY_BUF, start, len, "following-sibling")) return AX_FOLLOWING_SIBLING;
  if (sliceEqLit(QUERY_BUF, start, len, "preceding-sibling")) return AX_PRECEDING_SIBLING;
  if (sliceEqLit(QUERY_BUF, start, len, "following")) return AX_FOLLOWING;
  if (sliceEqLit(QUERY_BUF, start, len, "preceding")) return AX_PRECEDING;
  if (sliceEqLit(QUERY_BUF, start, len, "attribute")) return AX_ATTRIBUTE;
  if (sliceEqLit(QUERY_BUF, start, len, "self")) return AX_SELF;
  if (sliceEqLit(QUERY_BUF, start, len, "namespace")) return AX_NAMESPACE;
  return -1;
}

function lookupFunc(start: i32, len: i32): i32 {
  if (sliceEqLit(QUERY_BUF, start, len, "position")) return FN_POSITION;
  if (sliceEqLit(QUERY_BUF, start, len, "last")) return FN_LAST;
  if (sliceEqLit(QUERY_BUF, start, len, "count")) return FN_COUNT;
  if (sliceEqLit(QUERY_BUF, start, len, "name")) return FN_NAME;
  if (sliceEqLit(QUERY_BUF, start, len, "local-name")) return FN_LOCAL_NAME;
  if (sliceEqLit(QUERY_BUF, start, len, "namespace-uri")) return FN_NAMESPACE_URI;
  if (sliceEqLit(QUERY_BUF, start, len, "string")) return FN_STRING;
  if (sliceEqLit(QUERY_BUF, start, len, "concat")) return FN_CONCAT;
  if (sliceEqLit(QUERY_BUF, start, len, "starts-with")) return FN_STARTS_WITH;
  if (sliceEqLit(QUERY_BUF, start, len, "contains")) return FN_CONTAINS;
  if (sliceEqLit(QUERY_BUF, start, len, "substring")) return FN_SUBSTRING;
  if (sliceEqLit(QUERY_BUF, start, len, "string-length")) return FN_STRING_LENGTH;
  if (sliceEqLit(QUERY_BUF, start, len, "normalize-space")) return FN_NORMALIZE_SPACE;
  if (sliceEqLit(QUERY_BUF, start, len, "boolean")) return FN_BOOLEAN;
  if (sliceEqLit(QUERY_BUF, start, len, "not")) return FN_NOT;
  if (sliceEqLit(QUERY_BUF, start, len, "true")) return FN_TRUE;
  if (sliceEqLit(QUERY_BUF, start, len, "false")) return FN_FALSE;
  if (sliceEqLit(QUERY_BUF, start, len, "number")) return FN_NUMBER;
  if (sliceEqLit(QUERY_BUF, start, len, "sum")) return FN_SUM;
  if (sliceEqLit(QUERY_BUF, start, len, "floor")) return FN_FLOOR;
  if (sliceEqLit(QUERY_BUF, start, len, "ceiling")) return FN_CEILING;
  if (sliceEqLit(QUERY_BUF, start, len, "round")) return FN_ROUND;
  return -1;
}

// ---- Recursive Descent Parser ----
export function parseXPath(len: i32): i32 {
  qLen = len;
  qPos = 0;
  return parseOrExpr();
}

function parseOrExpr(): i32 {
  let left = parseAndExpr();
  while (consumeWord("or")) {
    const right = parseAndExpr();
    left = allocAst(EX_OR, left, right, 0);
  }
  return left;
}

function parseAndExpr(): i32 {
  let left = parseEqualityExpr();
  while (consumeWord("and")) {
    const right = parseEqualityExpr();
    left = allocAst(EX_AND, left, right, 0);
  }
  return left;
}

function parseEqualityExpr(): i32 {
  let left = parseRelationalExpr();
  while (true) {
    if (matchTwo(33, 61)) { // !=
      const right = parseRelationalExpr();
      left = allocAst(EX_NEQ, left, right, 0);
    } else if (matchOne(61)) { // =
      const right = parseRelationalExpr();
      left = allocAst(EX_EQ, left, right, 0);
    } else {
      break;
    }
  }
  return left;
}

function parseRelationalExpr(): i32 {
  let left = parseAdditiveExpr();
  while (true) {
    if (matchTwo(60, 61)) { // <=
      const right = parseAdditiveExpr();
      left = allocAst(EX_LE, left, right, 0);
    } else if (matchTwo(62, 61)) { // >=
      const right = parseAdditiveExpr();
      left = allocAst(EX_GE, left, right, 0);
    } else if (matchOne(60)) { // <
      const right = parseAdditiveExpr();
      left = allocAst(EX_LT, left, right, 0);
    } else if (matchOne(62)) { // >
      const right = parseAdditiveExpr();
      left = allocAst(EX_GT, left, right, 0);
    } else {
      break;
    }
  }
  return left;
}

function parseAdditiveExpr(): i32 {
  let left = parseMultiplicativeExpr();
  while (true) {
    skipWs();
    if (peekChar(0) == 43) { // +
      qPos += 1;
      const right = parseMultiplicativeExpr();
      left = allocAst(EX_ADD, left, right, 0);
    } else if (peekChar(0) == 45) { // -
      qPos += 1;
      const right = parseMultiplicativeExpr();
      left = allocAst(EX_SUB, left, right, 0);
    } else {
      break;
    }
  }
  return left;
}

function parseMultiplicativeExpr(): i32 {
  let left = parseUnaryExpr();
  while (true) {
    skipWs();
    if (peekChar(0) == 42) { // *
      qPos += 1;
      const right = parseUnaryExpr();
      left = allocAst(EX_MUL, left, right, 0);
    } else if (consumeWord("div")) {
      const right = parseUnaryExpr();
      left = allocAst(EX_DIV, left, right, 0);
    } else if (consumeWord("mod")) {
      const right = parseUnaryExpr();
      left = allocAst(EX_MOD, left, right, 0);
    } else {
      break;
    }
  }
  return left;
}

function parseUnaryExpr(): i32 {
  skipWs();
  if (peekChar(0) == 45) {
    qPos += 1;
    const inner = parseUnaryExpr();
    return allocAst(EX_NEG, inner, 0, 0);
  }
  return parseUnionExpr();
}

function parseUnionExpr(): i32 {
  let left = parsePathExpr();
  while (matchOne(124)) { // |
    const right = parsePathExpr();
    left = allocAst(EX_UNION, left, right, 0);
  }
  return left;
}

function parsePredicates(): i32 {
  let head: i32 = -1;
  let tail: i32 = -1;
  while (matchOne(91)) { // '['
    const expr = parseOrExpr();
    matchOne(93); // ']'
    if (head < 0) {
      head = expr;
      tail = expr;
    } else {
      setAstNext(tail, expr);
      tail = expr;
    }
  }
  return head;
}

function makeDescendantOrSelfStep(): i32 {
  const s = allocAst(EX_STEP, AX_DESCENDANT_OR_SELF, NT_NODE, -1);
  setAstExtra(s, -1, -1, 0);
  return s;
}

function parseStep(): i32 {
  skipWs();
  // Abbreviated '..'
  if (peekChar(0) == 46 && peekChar(1) == 46) {
    qPos += 2;
    const s = allocAst(EX_STEP, AX_PARENT, NT_NODE, -1);
    setAstExtra(s, -1, -1, 0);
    const preds = parsePredicates();
    setAstC(s, preds);
    return s;
  }
  // Abbreviated '.'
  if (peekChar(0) == 46) {
    qPos += 1;
    const s = allocAst(EX_STEP, AX_SELF, NT_NODE, -1);
    setAstExtra(s, -1, -1, 0);
    const preds = parsePredicates();
    setAstC(s, preds);
    return s;
  }

  let axis: i32 = AX_CHILD;
  // Abbreviated '@...'
  if (peekChar(0) == 64) {
    qPos += 1;
    axis = AX_ATTRIBUTE;
  } else {
    // Check explicit axis::
    const saved = qPos;
    if (isIdentStart(peekChar(0))) {
      const start = qPos;
      while (qPos < qLen && isIdentChar(peekChar(0))) qPos += 1;
      const wLen = qPos - start;
      skipWs();
      if (peekChar(0) == 58 && peekChar(1) == 58) {
        const ax = lookupAxis(start, wLen);
        if (ax >= 0) {
          qPos += 2;
          axis = ax;
        } else {
          qPos = saved;
        }
      } else {
        qPos = saved;
      }
    }
  }

  skipWs();
  let ntKind: i32 = NT_ANY;
  let prePack: i32 = -1;
  let locPack: i32 = -1;

  if (peekChar(0) == 42) {
    // '*'
    qPos += 1;
    ntKind = NT_ANY;
  } else if (isIdentStart(peekChar(0))) {
    const start = qPos;
    while (qPos < qLen && isIdentChar(peekChar(0))) qPos += 1;
    const len1 = qPos - start;
    const savedAfter1 = qPos;
    skipWs();
    if (peekChar(0) == 40) {
      // NodeType test: node(), text(), comment(), processing-instruction()
      qPos += 1;
      skipWs();
      if (peekChar(0) == 41) qPos += 1;
      if (sliceEqLit(QUERY_BUF, start, len1, "node")) ntKind = NT_NODE;
      else if (sliceEqLit(QUERY_BUF, start, len1, "text")) ntKind = NT_TEXT;
      else if (sliceEqLit(QUERY_BUF, start, len1, "comment")) ntKind = NT_COMMENT;
      else if (sliceEqLit(QUERY_BUF, start, len1, "processing-instruction")) ntKind = NT_PI;
      else ntKind = NT_NODE;
    } else {
      qPos = savedAfter1;
      if (peekChar(0) == 58 && peekChar(1) != 58) {
        // prefix:* or prefix:local
        qPos += 1;
        const pOff = poolAppendSlice(QUERY_BUF, start, len1);
        prePack = packSpan(pOff, len1);
        if (peekChar(0) == 42) {
          qPos += 1;
          ntKind = NT_NS_ANY;
        } else {
          const lStart = qPos;
          while (qPos < qLen && isIdentChar(peekChar(0))) qPos += 1;
          const lLen = qPos - lStart;
          const lOff = poolAppendSlice(QUERY_BUF, lStart, lLen);
          locPack = packSpan(lOff, lLen);
          ntKind = NT_NAME;
        }
      } else {
        const lOff = poolAppendSlice(QUERY_BUF, start, len1);
        locPack = packSpan(lOff, len1);
        ntKind = NT_NAME;
      }
    }
  }

  const preds = parsePredicates();
  const stepId = allocAst(EX_STEP, axis, ntKind, preds);
  setAstExtra(stepId, prePack, locPack, 0);
  return stepId;
}

function parseRelativeSteps(firstStep: i32): i32 {
  let head = firstStep;
  let tail = firstStep;
  while (true) {
    skipWs();
    if (peekChar(0) == 47 && peekChar(1) == 47) {
      qPos += 2;
      const ds = makeDescendantOrSelfStep();
      setAstNext(tail, ds);
      tail = ds;
      const nxt = parseStep();
      setAstNext(tail, nxt);
      tail = nxt;
    } else if (peekChar(0) == 47) {
      qPos += 1;
      const nxt = parseStep();
      setAstNext(tail, nxt);
      tail = nxt;
    } else {
      break;
    }
  }
  return head;
}

function isFunctionCallAhead(): bool {
  const saved = qPos;
  if (!isIdentStart(peekChar(0))) return false;
  const start = qPos;
  while (qPos < qLen && isIdentChar(peekChar(0))) qPos += 1;
  const wLen = qPos - start;
  skipWs();
  const isParen = peekChar(0) == 40;
  qPos = saved;
  if (!isParen) return false;
  // Distinguish node type tests from functions
  if (
    sliceEqLit(QUERY_BUF, start, wLen, "node") ||
    sliceEqLit(QUERY_BUF, start, wLen, "text") ||
    sliceEqLit(QUERY_BUF, start, wLen, "comment") ||
    sliceEqLit(QUERY_BUF, start, wLen, "processing-instruction")
  ) {
    return false;
  }
  return true;
}

function parseNumberLiteral(): i32 {
  let intPart: f64 = 0.0;
  let fracPart: f64 = 0.0;
  let fracScale: f64 = 1.0;
  let inFrac = false;
  while (qPos < qLen) {
    const c = peekChar(0);
    if (c >= 48 && c <= 57) {
      if (!inFrac) {
        intPart = intPart * 10.0 + <f64>(c - 48);
      } else {
        fracScale *= 10.0;
        fracPart += <f64>(c - 48) / fracScale;
      }
      qPos += 1;
    } else if (c == 46 && !inFrac) {
      inFrac = true;
      qPos += 1;
    } else {
      break;
    }
  }
  const id = allocAst(EX_NUMBER, 0, 0, 0);
  setAstNum(id, intPart + fracPart);
  return id;
}

function parsePathExpr(): i32 {
  skipWs();
  const c = peekChar(0);

  // Primary expression forms: '(', string literal, number literal, function call
  let primary: i32 = -1;
  if (c == 40) {
    // '(' Expr ')'
    qPos += 1;
    primary = parseOrExpr();
    matchOne(41);
  } else if (c == 34 || c == 39) {
    // String literal
    const quote = c;
    qPos += 1;
    const start = qPos;
    while (qPos < qLen && peekChar(0) != quote) qPos += 1;
    const len = qPos - start;
    if (peekChar(0) == quote) qPos += 1;
    const off = poolAppendSlice(QUERY_BUF, start, len);
    primary = allocAst(EX_LITERAL, off, len, 0);
  } else if ((c >= 48 && c <= 57) || (c == 46 && peekChar(1) >= 48 && peekChar(1) <= 57)) {
    primary = parseNumberLiteral();
  } else if (isFunctionCallAhead()) {
    const start = qPos;
    while (qPos < qLen && isIdentChar(peekChar(0))) qPos += 1;
    const wLen = qPos - start;
    const fnId = lookupFunc(start, wLen);
    skipWs();
    qPos += 1; // '('
    skipWs();
    let argHead: i32 = -1;
    let argTail: i32 = -1;
    let argCount: i32 = 0;
    if (peekChar(0) != 41) {
      while (true) {
        const arg = parseOrExpr();
        argCount += 1;
        if (argHead < 0) {
          argHead = arg;
          argTail = arg;
        } else {
          setAstNext(argTail, arg);
          argTail = arg;
        }
        if (!matchOne(44)) break; // ','
      }
    }
    matchOne(41); // ')'
    primary = allocAst(EX_FUNC, fnId, argHead, argCount);
  }

  if (primary >= 0) {
    const preds = parsePredicates();
    let tailSteps: i32 = -1;
    skipWs();
    if (peekChar(0) == 47 && peekChar(1) == 47) {
      qPos += 2;
      const ds = makeDescendantOrSelfStep();
      const s = parseStep();
      setAstNext(ds, s);
      parseRelativeSteps(s);
      tailSteps = ds;
    } else if (peekChar(0) == 47) {
      qPos += 1;
      const s = parseStep();
      tailSteps = parseRelativeSteps(s);
    }
    if (preds >= 0 || tailSteps >= 0) {
      return allocAst(EX_FILTER, primary, preds, tailSteps);
    }
    return primary;
  }

  // Absolute location path: '//' or '/'
  if (c == 47 && peekChar(1) == 47) {
    qPos += 2;
    const ds = makeDescendantOrSelfStep();
    const first = parseStep();
    setAstNext(ds, first);
    parseRelativeSteps(first);
    return allocAst(EX_PATH, 1, ds, 0);
  }
  if (c == 47) {
    qPos += 1;
    skipWs();
    const nxt = peekChar(0);
    if (nxt == 42 || nxt == 46 || nxt == 64 || isIdentStart(nxt)) {
      const first = parseStep();
      const chain = parseRelativeSteps(first);
      return allocAst(EX_PATH, 1, chain, 0);
    }
    return allocAst(EX_PATH, 1, -1, 0);
  }

  // Relative location path
  const first = parseStep();
  const chain = parseRelativeSteps(first);
  return allocAst(EX_PATH, 0, chain, 0);
}
