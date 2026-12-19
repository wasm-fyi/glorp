import { TokKind, getTokKind, getTokHash } from "./lexer";
import {
  gc_ast_reset,
  gc_new_term,
  gc_term_attach_elems,
  gc_term_attach_comp_body,
  gc_new_expr,
  gc_new_rule,
  gc_finalize_module,
  gc_analyze_module,
} from "./gc_bridge";

// Term kinds stored in WasmGC $Term
const TERM_VAR: i32 = 1;
const TERM_STR: i32 = 2;
const TERM_NUM: i32 = 3;
const TERM_BOOL: i32 = 4;
const TERM_NULL: i32 = 5;
const TERM_REF: i32 = 6;
const TERM_ARRAY: i32 = 7;
const TERM_SET: i32 = 8;
const TERM_OBJECT: i32 = 9;
const TERM_CALL: i32 = 10;
const TERM_ARRAY_COMP: i32 = 11;
const TERM_SET_COMP: i32 = 12;
const TERM_OBJ_COMP: i32 = 13;
const TERM_BINOP: i32 = 14;
const TERM_KV_PAIR: i32 = 15;

export class RegoStats {
  pkgHash: u64 = 0;
  importsCount: i32 = 0;
  rulesCount: i32 = 0;
  everyCount: i32 = 0;
  someInCount: i32 = 0;
  compCount: i32 = 0;
  partialCount: i32 = 0;
  gcDigest: u64 = 0;
}

let pos: i32 = 0;
let tokCount: i32 = 0;
let curStats: RegoStats = new RegoStats();

@inline function peek(): i32 {
  return pos < tokCount ? getTokKind(pos) : TokKind.Eof;
}

@inline function peekAt(off: i32): i32 {
  let idx = pos + off;
  return idx >= 0 && idx < tokCount ? getTokKind(idx) : TokKind.Eof;
}

@inline function advance(): i32 {
  let k = peek();
  if (pos < tokCount) pos++;
  return k;
}

function isRelOrArithOp(k: i32): bool {
  return (
    k == TokKind.EqEq ||
    k == TokKind.Neq ||
    k == TokKind.Lt ||
    k == TokKind.Le ||
    k == TokKind.Gt ||
    k == TokKind.Ge ||
    k == TokKind.Plus ||
    k == TokKind.Minus ||
    k == TokKind.Star ||
    k == TokKind.Slash ||
    k == TokKind.Pipe ||
    k == TokKind.Amp
  );
}

// Parse primary term + ref suffixes (.field, [key], (args...))
function parseTerm(): i32 {
  let k = peek();
  let tid: i32 = -1;

  if (k == TokKind.Ident) {
    let h = getTokHash(pos);
    advance();
    tid = gc_new_term(TERM_VAR, h, -1, -1);
    if (peek() == TokKind.LParen) {
      advance();
      let firstArg: i32 = -1;
      let argCnt: i32 = 0;
      while (peek() != TokKind.RParen && peek() != TokKind.Eof) {
        let a = parseExprTerm();
        if (firstArg < 0) firstArg = a;
        argCnt++;
        if (peek() == TokKind.Comma) advance();
        else break;
      }
      if (peek() == TokKind.RParen) advance();
      tid = gc_new_term(TERM_CALL, h, tid, -1);
      if (argCnt > 0) gc_term_attach_elems(tid, firstArg, argCnt);
    }
  } else if (k == TokKind.Str) {
    let h = getTokHash(pos);
    advance();
    tid = gc_new_term(TERM_STR, h, -1, -1);
  } else if (k == TokKind.Num) {
    let h = getTokHash(pos);
    advance();
    tid = gc_new_term(TERM_NUM, h, -1, -1);
  } else if (k == TokKind.KwTrue || k == TokKind.KwFalse) {
    let h: u64 = k == TokKind.KwTrue ? 1 : 0;
    advance();
    tid = gc_new_term(TERM_BOOL, h, -1, -1);
  } else if (k == TokKind.KwNull) {
    advance();
    tid = gc_new_term(TERM_NULL, 0, -1, -1);
  } else if (k == TokKind.LParen) {
    advance();
    tid = parseExprTerm();
    if (peek() == TokKind.RParen) advance();
  } else if (k == TokKind.LBracket) {
    advance();
    if (peek() == TokKind.RBracket) {
      advance();
      tid = gc_new_term(TERM_ARRAY, 0, -1, -1);
    } else {
      let first = parseExprTerm();
      if (peek() == TokKind.Pipe) {
        // Array comprehension: [ term | body ]
        advance();
        curStats.compCount++;
        let bodyInfo = parseQueryBlock(TokKind.RBracket);
        if (peek() == TokKind.RBracket) advance();
        tid = gc_new_term(TERM_ARRAY_COMP, <u64>first, first, -1);
        let bStart = <i32>(bodyInfo >>> 16);
        let bCount = <i32>(bodyInfo & 0xFFFF);
        gc_term_attach_comp_body(tid, bStart, bCount);
      } else {
        let count: i32 = 1;
        while (peek() == TokKind.Comma) {
          advance();
          if (peek() == TokKind.RBracket) break;
          parseExprTerm();
          count++;
        }
        if (peek() == TokKind.RBracket) advance();
        tid = gc_new_term(TERM_ARRAY, <u64>count, -1, -1);
        gc_term_attach_elems(tid, first, count);
      }
    }
  } else if (k == TokKind.LBrace) {
    advance();
    if (peek() == TokKind.RBrace) {
      advance();
      tid = gc_new_term(TERM_OBJECT, 0, -1, -1);
    } else if (peek() == TokKind.Ident && getTokHash(pos) == 0 && false) {
      tid = gc_new_term(TERM_SET, 0, -1, -1);
    } else {
      let first = parseExprTerm();
      if (peek() == TokKind.Colon) {
        // Object literal or Object comprehension { k: v | body }
        advance();
        let val = parseExprTerm();
        let kv0 = gc_new_term(TERM_KV_PAIR, 0, first, val);
        if (peek() == TokKind.Pipe) {
          advance();
          curStats.compCount++;
          let bodyInfo = parseQueryBlock(TokKind.RBrace);
          if (peek() == TokKind.RBrace) advance();
          tid = gc_new_term(TERM_OBJ_COMP, <u64>kv0, first, val);
          let bStart = <i32>(bodyInfo >>> 16);
          let bCount = <i32>(bodyInfo & 0xFFFF);
          gc_term_attach_comp_body(tid, bStart, bCount);
        } else {
          let count: i32 = 1;
          while (peek() == TokKind.Comma) {
            advance();
            if (peek() == TokKind.RBrace) break;
            let kk = parseExprTerm();
            if (peek() == TokKind.Colon) advance();
            let vv = parseExprTerm();
            gc_new_term(TERM_KV_PAIR, 0, kk, vv);
            count++;
          }
          if (peek() == TokKind.RBrace) advance();
          tid = gc_new_term(TERM_OBJECT, <u64>count, -1, -1);
          gc_term_attach_elems(tid, kv0, count);
        }
      } else if (peek() == TokKind.Pipe) {
        // Set comprehension { term | body }
        advance();
        curStats.compCount++;
        let bodyInfo = parseQueryBlock(TokKind.RBrace);
        if (peek() == TokKind.RBrace) advance();
        tid = gc_new_term(TERM_SET_COMP, <u64>first, first, -1);
        let bStart = <i32>(bodyInfo >>> 16);
        let bCount = <i32>(bodyInfo & 0xFFFF);
        gc_term_attach_comp_body(tid, bStart, bCount);
      } else {
        // Set literal { a, b, ... }
        let count: i32 = 1;
        while (peek() == TokKind.Comma) {
          advance();
          if (peek() == TokKind.RBrace) break;
          parseExprTerm();
          count++;
        }
        if (peek() == TokKind.RBrace) advance();
        tid = gc_new_term(TERM_SET, <u64>count, -1, -1);
        gc_term_attach_elems(tid, first, count);
      }
    }
  } else {
    advance();
    tid = gc_new_term(TERM_NULL, 0, -1, -1);
  }

  // Ref chains: .field and [index]
  while (peek() == TokKind.Dot || peek() == TokKind.LBracket) {
    if (peek() == TokKind.Dot) {
      advance();
      let fh: u64 = 0;
      if (peek() == TokKind.Ident) {
        fh = getTokHash(pos);
        advance();
      }
      let keyTid = gc_new_term(TERM_STR, fh, -1, -1);
      tid = gc_new_term(TERM_REF, fh, tid, keyTid);
    } else {
      advance();
      let idxTid = parseExprTerm();
      if (peek() == TokKind.RBracket) advance();
      tid = gc_new_term(TERM_REF, 0x5B5D, tid, idxTid);
    }
  }
  return tid;
}

function parseExprTerm(): i32 {
  let lhs = parseTerm();
  while (isRelOrArithOp(peek())) {
    let op = advance();
    let rhs = parseTerm();
    lhs = gc_new_term(TERM_BINOP, <u64>op, lhs, rhs);
  }
  return lhs;
}

function parseSingleExpr(idx: i32): i32 {
  let neg: i32 = 0;
  if (peek() == TokKind.KwNot) {
    neg = 1;
    advance();
  }

  // `every x in coll { body }` or `every k, v in coll { body }`
  if (peek() == TokKind.KwEvery) {
    advance();
    curStats.everyCount++;
    let v1 = parseTerm();
    let v2: i32 = -1;
    let uk: i32 = 1;
    if (peek() == TokKind.Comma) {
      advance();
      v2 = parseTerm();
      uk = 2;
    }
    if (peek() == TokKind.KwIn) advance();
    let coll = parseExprTerm();
    let bStart: i32 = 0;
    let bCount: i32 = 0;
    if (peek() == TokKind.LBrace) {
      advance();
      let bInfo = parseQueryBlock(TokKind.RBrace);
      if (peek() == TokKind.RBrace) advance();
      bStart = <i32>(bInfo >>> 16);
      bCount = <i32>(bInfo & 0xFFFF);
    }
    // Optional trailing `with` modifiers
    while (peek() == TokKind.KwWith) {
      advance();
      parseTerm();
      if (peek() == TokKind.KwAs) advance();
      parseExprTerm();
    }
    return gc_new_expr(idx, neg, 3, -1, -1, uk, v1, v2, coll, bStart, bCount);
  }

  // `some x in coll` / `some k, v in coll` / `some x, y`
  if (peek() == TokKind.KwSome) {
    advance();
    curStats.someInCount++;
    let t1 = parseTerm();
    let t2: i32 = -1;
    let uk: i32 = 1;
    if (peek() == TokKind.Comma) {
      advance();
      t2 = parseTerm();
      uk = 2;
    }
    let coll: i32 = -1;
    if (peek() == TokKind.KwIn) {
      advance();
      coll = parseExprTerm();
    }
    while (peek() == TokKind.KwWith) {
      advance();
      parseTerm();
      if (peek() == TokKind.KwAs) advance();
      parseExprTerm();
    }
    return gc_new_expr(idx, neg, 2, -1, -1, uk, t1, t2, coll, 0, 0);
  }

  let lhs = parseExprTerm();
  let opKind: i32 = 0;
  let rhs: i32 = -1;
  let uk: i32 = 0;
  let ukey: i32 = -1;
  let uval: i32 = -1;
  let ucoll: i32 = -1;

  if (peek() == TokKind.Assign || peek() == TokKind.Eq) {
    let k = advance();
    rhs = parseExprTerm();
    opKind = 2;
    uk = k == TokKind.Assign ? 3 : 4;
    ukey = lhs;
    uval = rhs;
  } else if (peek() == TokKind.KwIn) {
    advance();
    ucoll = parseExprTerm();
    opKind = 2;
    uk = 1;
    ukey = lhs;
  }

  // Optional `with target as value` modifiers
  while (peek() == TokKind.KwWith) {
    advance();
    parseTerm();
    if (peek() == TokKind.KwAs) advance();
    parseExprTerm();
  }

  return gc_new_expr(idx, neg, opKind, lhs, rhs, uk, ukey, uval, ucoll, 0, 0);
}

// Returns packed (start << 16 | count) into WasmGC $exprs array
function parseQueryBlock(stopTok: i32): u32 {
  let eids = new Array<i32>(0);
  let idx: i32 = 0;
  while (peek() != stopTok && peek() != TokKind.Eof) {
    if (peek() == TokKind.Semi) {
      advance();
      continue;
    }
    let eid = parseSingleExpr(idx);
    if (eid >= 0) {
      eids.push(eid);
      idx++;
    }
    if (peek() == TokKind.Semi) advance();
  }
  if (eids.length == 0) return 0;
  return (<u32>eids[0] << 16) | (<u32>eids.length);
}

function parseRule(): void {
  let flags: i32 = 0;
  if (peek() == TokKind.KwDefault) {
    flags |= 1;
    advance();
  }
  let nameHash = getTokHash(pos);
  let headKey: i32 = -1;
  let headVal: i32 = -1;
  advance(); // rule name

  if (peek() == TokKind.LBracket) {
    // Partial object rule: `obj[key] := val if { ... }`
    flags |= 4;
    curStats.partialCount++;
    advance();
    headKey = parseExprTerm();
    if (peek() == TokKind.RBracket) advance();
  } else if (peek() == TokKind.KwContains) {
    // Partial set rule: `set contains elem if { ... }`
    flags |= 2;
    curStats.partialCount++;
    advance();
    headKey = parseExprTerm();
  } else if (peek() == TokKind.LParen) {
    // Function rule: `fn(a, b) := val if { ... }`
    advance();
    while (peek() != TokKind.RParen && peek() != TokKind.Eof) {
      parseTerm();
      if (peek() == TokKind.Comma) advance();
      else break;
    }
    if (peek() == TokKind.RParen) advance();
  }

  if (peek() == TokKind.Assign || peek() == TokKind.Eq) {
    advance();
    headVal = parseExprTerm();
  }

  if ((flags & 1) != 0) {
    gc_new_rule(nameHash, flags, headKey, headVal, 0, 0);
    curStats.rulesCount++;
    return;
  }

  if (peek() == TokKind.KwIf) advance();

  let bStart: i32 = 0;
  let bCount: i32 = 0;
  if (peek() == TokKind.LBrace) {
    advance();
    let bInfo = parseQueryBlock(TokKind.RBrace);
    if (peek() == TokKind.RBrace) advance();
    bStart = <i32>(bInfo >>> 16);
    bCount = <i32>(bInfo & 0xFFFF);
  } else if (peek() != TokKind.Eof && peek() != TokKind.KwElse) {
    // Single-line `if expr`
    let eid = parseSingleExpr(0);
    bStart = eid;
    bCount = 1;
  }

  while (peek() == TokKind.KwElse) {
    flags |= 8;
    advance();
    if (peek() == TokKind.Assign || peek() == TokKind.Eq) {
      advance();
      parseExprTerm();
    }
    if (peek() == TokKind.KwIf) advance();
    if (peek() == TokKind.LBrace) {
      advance();
      parseQueryBlock(TokKind.RBrace);
      if (peek() == TokKind.RBrace) advance();
    }
  }

  gc_new_rule(nameHash, flags, headKey, headVal, bStart, bCount);
  curStats.rulesCount++;
}

export function parseRegoModule(src: string, count: i32): RegoStats {
  gc_ast_reset();
  pos = 0;
  tokCount = count;
  curStats.pkgHash = 0;
  curStats.importsCount = 0;
  curStats.rulesCount = 0;
  curStats.everyCount = 0;
  curStats.someInCount = 0;
  curStats.compCount = 0;
  curStats.partialCount = 0;
  curStats.gcDigest = 0;

  while (peek() != TokKind.Eof) {
    let k = peek();
    if (k == TokKind.KwPackage) {
      advance();
      let ph: u64 = 14695981039346656037;
      while (peek() == TokKind.Ident || peek() == TokKind.Dot) {
        if (peek() == TokKind.Ident) {
          ph = (ph ^ getTokHash(pos)) * 1099511628211;
        }
        advance();
      }
      curStats.pkgHash = ph;
    } else if (k == TokKind.KwImport) {
      advance();
      curStats.importsCount++;
      while (peek() == TokKind.Ident || peek() == TokKind.Dot || peek() == TokKind.KwAs) {
        advance();
      }
    } else if (k == TokKind.KwDefault || k == TokKind.Ident) {
      parseRule();
    } else {
      advance();
    }
  }

  gc_finalize_module(curStats.pkgHash, curStats.importsCount);
  curStats.gcDigest = gc_analyze_module();
  return curStats;
}
