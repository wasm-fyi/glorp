import {
  getTokHash,
  getTokKind,
  TK_AND,
  TK_ASSERT,
  TK_BANG,
  TK_BITAND,
  TK_BITOR,
  TK_BITXOR,
  TK_COLON,
  TK_COLON2,
  TK_COLON3,
  TK_COMMA,
  TK_DIV,
  TK_DOLLAR,
  TK_DOT,
  TK_ELSE,
  TK_EOF,
  TK_EQ,
  TK_EQEQ,
  TK_ERROR,
  TK_FALSE,
  TK_FOR,
  TK_FUNCTION,
  TK_GE,
  TK_GT,
  TK_IDENT,
  TK_IF,
  TK_IMPORT,
  TK_IMPORTSTR,
  TK_IN,
  TK_LBRACE,
  TK_LBRACKET,
  TK_LE,
  TK_LOCAL,
  TK_LPAREN,
  TK_LT,
  TK_MINUS,
  TK_MOD,
  TK_MUL,
  TK_NEQ,
  TK_NULL,
  TK_NUMBER,
  TK_OR,
  TK_PLUS,
  TK_PLUS_COLON,
  TK_PLUS_COLON2,
  TK_PLUS_COLON3,
  TK_RBRACE,
  TK_RBRACKET,
  TK_RPAREN,
  TK_SELF,
  TK_SEMI,
  TK_SHL,
  TK_SHR,
  TK_STRING,
  TK_SUPER,
  TK_TAILSTRICT,
  TK_THEN,
  TK_TILDE,
  TK_TRUE,
} from "./lexer";

@external("gc_ast", "ast_reset")
export declare function ast_reset(): void;

@external("gc_ast", "ast_new_lit")
declare function ast_new_lit(lt: i32, hv: i32): i32;

@external("gc_ast", "ast_new_var")
declare function ast_new_var(vk: i32, nh: i32): i32;

@external("gc_ast", "ast_new_binop")
declare function ast_new_binop(op: i32, l: i32, r: i32): i32;

@external("gc_ast", "ast_new_if")
declare function ast_new_if(c: i32, t: i32, e: i32): i32;

@external("gc_ast", "ast_new_local")
declare function ast_new_local(nh: i32, rhs: i32, body: i32): i32;

@external("gc_ast", "ast_new_field")
declare function ast_new_field(ne: i32, pm: i32, vis: i32, val: i32): i32;

@external("gc_ast", "ast_new_obj")
declare function ast_new_obj(nf: i32, nl: i32, ic: i32): i32;

@external("gc_ast", "ast_obj_set_field")
declare function ast_obj_set_field(obj_idx: i32, slot: i32, field_idx: i32): void;

@external("gc_ast", "ast_new_comp")
declare function ast_new_comp(body: i32, vh: i32, arr: i32, cond: i32): i32;

@external("gc_ast", "ast_new_apply")
declare function ast_new_apply(fn_e: i32, na: i32, a0: i32, a1: i32): i32;

@external("gc_ast", "ast_new_func")
declare function ast_new_func(np: i32, ph: i32, body: i32): i32;

@external("gc_ast", "ast_new_index")
declare function ast_new_index(tgt: i32, key: i32, is_sup: i32): i32;

@external("gc_ast", "ast_hash_node")
export declare function ast_hash_node(idx: i32): u64;

@external("gc_ast", "ast_count_nodes")
export declare function ast_count_nodes(): i32;

let pos: i32 = 0;
export let parseErrors: i32 = 0;
export let plusMergeCount: i32 = 0;
export let compCount: i32 = 0;
export let localCount: i32 = 0;

// Static field scratch buffer for nested object literals (max 64 fields per object)
const tempFieldsBuf: usize = memory.data(64 * 4 * 8);
let fieldDepth: i32 = 0;

@inline
function peek(): i32 {
  return getTokKind(pos);
}

@inline
function peekAt(off: i32): i32 {
  return getTokKind(pos + off);
}

@inline
function eat(k: i32): bool {
  if (peek() == k) {
    pos++;
    return true;
  }
  return false;
}

function getBinPrec(k: i32): i32 {
  if (k == TK_MUL || k == TK_DIV || k == TK_MOD) return 11;
  if (k == TK_PLUS || k == TK_MINUS) return 10;
  if (k == TK_SHL || k == TK_SHR) return 9;
  if (k == TK_LT || k == TK_LE || k == TK_GT || k == TK_GE || k == TK_IN) return 8;
  if (k == TK_EQEQ || k == TK_NEQ) return 7;
  if (k == TK_BITAND) return 6;
  if (k == TK_BITXOR) return 5;
  if (k == TK_BITOR) return 4;
  if (k == TK_AND) return 3;
  if (k == TK_OR) return 2;
  return 0;
}

function parseParams(): i32 {
  let nParams: i32 = 0;
  let pHash: i32 = <i32>0x811c9dc5;
  if (!eat(TK_LPAREN)) {
    parseErrors++;
    return 0;
  }
  while (peek() != TK_RPAREN && peek() != TK_EOF) {
    if (peek() == TK_IDENT) {
      pHash = (pHash ^ getTokHash(pos)) * 16777619;
      pos++;
      nParams++;
      if (eat(TK_EQ)) {
        const _def = parseExpr(0);
      }
    } else {
      parseErrors++;
      pos++;
    }
    if (!eat(TK_COMMA)) break;
  }
  if (!eat(TK_RPAREN)) parseErrors++;
  return (nParams << 24) ^ (pHash & 0x00FFFFFF);
}

function parseFieldSep(): i32 {
  const k = peek();
  if (k == TK_COLON) { pos++; return 0; }
  if (k == TK_COLON2) { pos++; return 1; }
  if (k == TK_COLON3) { pos++; return 2; }
  if (k == TK_PLUS_COLON) { pos++; plusMergeCount++; return 0x10; }
  if (k == TK_PLUS_COLON2) { pos++; plusMergeCount++; return 0x11; }
  if (k == TK_PLUS_COLON3) { pos++; plusMergeCount++; return 0x12; }
  return -1;
}

function parseObject(): i32 {
  if (!eat(TK_LBRACE)) {
    parseErrors++;
    return ast_new_lit(0, 0);
  }
  const slotBase = tempFieldsBuf + <usize>(fieldDepth * 64 * 4);
  fieldDepth++;
  let nf: i32 = 0;
  let nl: i32 = 0;
  let isComp: i32 = 0;

  while (peek() != TK_RBRACE && peek() != TK_EOF) {
    if (eat(TK_LOCAL)) {
      while (true) {
        const nameH = getTokHash(pos);
        if (!eat(TK_IDENT)) { parseErrors++; break; }
        localCount++;
        nl++;
        let rhs: i32 = -1;
        if (peek() == TK_LPAREN) {
          const pInfo = parseParams();
          if (!eat(TK_EQ)) parseErrors++;
          const body = parseExpr(0);
          rhs = ast_new_func((pInfo >> 24) & 0xFF, pInfo, body);
        } else {
          if (!eat(TK_EQ)) parseErrors++;
          rhs = parseExpr(0);
        }
        const _locNode = ast_new_local(nameH, rhs, -1);
        if (peek() == TK_COMMA && peekAt(1) == TK_IDENT && (peekAt(2) == TK_EQ || peekAt(2) == TK_LPAREN)) {
          pos++;
          continue;
        }
        break;
      }
      if (!eat(TK_COMMA) && !eat(TK_SEMI)) {
        if (peek() != TK_RBRACE && peek() != TK_FOR) break;
      }
      continue;
    }

    if (eat(TK_ASSERT)) {
      const cond = parseExpr(0);
      if (eat(TK_COLON)) {
        const _msg = parseExpr(0);
      }
      const _aNode = ast_new_if(cond, ast_new_lit(1, 1), ast_new_lit(0, 0));
      if (!eat(TK_COMMA)) {
        if (peek() != TK_RBRACE) break;
      }
      continue;
    }

    // Object comprehension `{ [keyExpr]: valExpr for x in arr if cond }` or field
    let nameExpr: i32 = -1;
    let isBracketName = false;
    if (eat(TK_LBRACKET)) {
      isBracketName = true;
      nameExpr = parseExpr(0);
      if (!eat(TK_RBRACKET)) parseErrors++;
    } else if (peek() == TK_IDENT || peek() == TK_STRING) {
      nameExpr = ast_new_lit(3, getTokHash(pos));
      pos++;
    } else {
      parseErrors++;
      pos++;
      continue;
    }

    // Optional method sugar `foo(x, y): body`
    let methodParams: i32 = -1;
    if (!isBracketName && peek() == TK_LPAREN) {
      methodParams = parseParams();
    }

    const sep = parseFieldSep();
    if (sep < 0) {
      parseErrors++;
      break;
    }
    const plusMerge = (sep & 0x10) != 0 ? 1 : 0;
    const vis = sep & 0x0F;
    let valExpr = parseExpr(0);
    if (methodParams >= 0) {
      valExpr = ast_new_func((methodParams >> 24) & 0xFF, methodParams, valExpr);
    }

    const fldNode = ast_new_field(nameExpr, plusMerge, vis, valExpr);
    if (nf < 64) {
      store<i32>(slotBase + <usize>(nf << 2), fldNode);
      nf++;
    }

    // Check object comprehension `for x in arr ...`
    if (eat(TK_FOR)) {
      isComp = 1;
      compCount++;
      const varH = getTokHash(pos);
      if (!eat(TK_IDENT)) parseErrors++;
      if (!eat(TK_IN)) parseErrors++;
      const arrE = parseExpr(0);
      let condE: i32 = -1;
      if (eat(TK_IF)) {
        condE = parseExpr(0);
      }
      while (eat(TK_FOR)) {
        const vh2 = getTokHash(pos);
        if (!eat(TK_IDENT)) parseErrors++;
        if (!eat(TK_IN)) parseErrors++;
        const a2 = parseExpr(0);
        let c2: i32 = -1;
        if (eat(TK_IF)) c2 = parseExpr(0);
        const _nested = ast_new_comp(fldNode, vh2, a2, c2);
      }
      const _compNode = ast_new_comp(fldNode, varH, arrE, condE);
      break;
    }

    if (!eat(TK_COMMA)) {
      if (peek() != TK_RBRACE) break;
    }
  }

  if (!eat(TK_RBRACE)) parseErrors++;

  const objIdx = ast_new_obj(nf, nl, isComp);
  for (let i: i32 = 0; i < nf; i++) {
    ast_obj_set_field(objIdx, i, load<i32>(slotBase + <usize>(i << 2)));
  }
  fieldDepth--;
  return objIdx;
}

function parseArrayOrComp(): i32 {
  if (!eat(TK_LBRACKET)) {
    parseErrors++;
    return ast_new_lit(0, 0);
  }
  if (eat(TK_RBRACKET)) {
    return ast_new_apply(ast_new_var(0, 0), 0, -1, -1);
  }
  const first = parseExpr(0);
  if (eat(TK_FOR)) {
    compCount++;
    let curBody = first;
    while (true) {
      const vh = getTokHash(pos);
      if (!eat(TK_IDENT)) parseErrors++;
      if (!eat(TK_IN)) parseErrors++;
      const arrE = parseExpr(0);
      let condE: i32 = -1;
      if (eat(TK_IF)) {
        condE = parseExpr(0);
      }
      curBody = ast_new_comp(curBody, vh, arrE, condE);
      if (!eat(TK_FOR)) break;
    }
    if (eat(TK_COMMA)) {
      // optional trailing comma in comprehension
    }
    if (!eat(TK_RBRACKET)) parseErrors++;
    return curBody;
  }

  let acc = first;
  while (eat(TK_COMMA)) {
    if (peek() == TK_RBRACKET) break;
    const nextEl = parseExpr(0);
    acc = ast_new_binop(99, acc, nextEl);
  }
  if (!eat(TK_RBRACKET)) parseErrors++;
  return acc;
}

function parsePostfix(): i32 {
  let expr = parseAtom();
  while (true) {
    if (eat(TK_DOT)) {
      const fieldH = getTokHash(pos);
      if (!eat(TK_IDENT)) { parseErrors++; break; }
      expr = ast_new_index(expr, ast_new_lit(3, fieldH), 0);
      continue;
    }
    if (eat(TK_LBRACKET)) {
      let key1: i32 = -1;
      if (!eat(TK_COLON)) {
        key1 = parseExpr(0);
        if (eat(TK_COLON)) {
          // slice [a:b:s]
          let key2: i32 = -1;
          if (peek() != TK_COLON && peek() != TK_RBRACKET) key2 = parseExpr(0);
          if (eat(TK_COLON) && peek() != TK_RBRACKET) {
            const _step = parseExpr(0);
          }
          key1 = ast_new_binop(98, key1, key2);
        }
      } else {
        let key2: i32 = -1;
        if (peek() != TK_COLON && peek() != TK_RBRACKET) key2 = parseExpr(0);
        if (eat(TK_COLON) && peek() != TK_RBRACKET) {
          const _step = parseExpr(0);
        }
        key1 = key2;
      }
      if (!eat(TK_RBRACKET)) parseErrors++;
      expr = ast_new_index(expr, key1, 0);
      continue;
    }
    if (eat(TK_LPAREN)) {
      let na: i32 = 0;
      let a0: i32 = -1;
      let a1: i32 = -1;
      while (peek() != TK_RPAREN && peek() != TK_EOF) {
        let argVal: i32 = -1;
        if (peek() == TK_IDENT && peekAt(1) == TK_EQ) {
          pos += 2; // named argument `k=v`
          argVal = parseExpr(0);
        } else {
          argVal = parseExpr(0);
        }
        if (na == 0) a0 = argVal;
        else if (na == 1) a1 = argVal;
        else a1 = ast_new_binop(97, a1, argVal);
        na++;
        if (!eat(TK_COMMA)) break;
      }
      if (!eat(TK_RPAREN)) parseErrors++;
      const _ts = eat(TK_TAILSTRICT);
      expr = ast_new_apply(expr, na, a0, a1);
      continue;
    }
    if (peek() == TK_LBRACE) {
      // Implicit `+ { ... }` object inheritance sugar (`base { field +: val }`)
      const rhsObj = parseObject();
      expr = ast_new_binop(TK_PLUS, expr, rhsObj);
      continue;
    }
    break;
  }
  return expr;
}

function parseAtom(): i32 {
  const k = peek();
  if (k == TK_NULL) { pos++; return ast_new_lit(0, 0); }
  if (k == TK_TRUE) { pos++; return ast_new_lit(1, 1); }
  if (k == TK_FALSE) { pos++; return ast_new_lit(1, 0); }
  if (k == TK_NUMBER) { const h = getTokHash(pos); pos++; return ast_new_lit(2, h); }
  if (k == TK_STRING) { const h = getTokHash(pos); pos++; return ast_new_lit(3, h); }
  if (k == TK_IDENT) { const h = getTokHash(pos); pos++; return ast_new_var(0, h); }
  if (k == TK_SELF) { pos++; return ast_new_var(1, 1); }
  if (k == TK_SUPER) {
    pos++;
    if (eat(TK_DOT)) {
      const fh = getTokHash(pos);
      if (!eat(TK_IDENT)) parseErrors++;
      return ast_new_index(ast_new_var(2, 2), ast_new_lit(3, fh), 1);
    }
    if (eat(TK_LBRACKET)) {
      const key = parseExpr(0);
      if (!eat(TK_RBRACKET)) parseErrors++;
      return ast_new_index(ast_new_var(2, 2), key, 1);
    }
    return ast_new_var(2, 2);
  }
  if (k == TK_DOLLAR) { pos++; return ast_new_var(3, 3); }
  if (k == TK_LBRACE) return parseObject();
  if (k == TK_LBRACKET) return parseArrayOrComp();
  if (eat(TK_LPAREN)) {
    const inner = parseExpr(0);
    if (!eat(TK_RPAREN)) parseErrors++;
    return inner;
  }
  parseErrors++;
  pos++;
  return ast_new_lit(0, 0);
}

function parseUnary(): i32 {
  const k = peek();
  if (k == TK_MINUS || k == TK_PLUS || k == TK_BANG || k == TK_TILDE) {
    pos++;
    return ast_new_binop(k, ast_new_lit(0, 0), parseUnary());
  }
  return parsePostfix();
}

export function parseExpr(minPrec: i32): i32 {
  const k = peek();
  if (k == TK_LOCAL) {
    pos++;
    localCount++;
    const nameH = getTokHash(pos);
    if (!eat(TK_IDENT)) parseErrors++;
    let rhs: i32 = -1;
    if (peek() == TK_LPAREN) {
      const pInfo = parseParams();
      if (!eat(TK_EQ)) parseErrors++;
      const fbody = parseExpr(0);
      rhs = ast_new_func((pInfo >> 24) & 0xFF, pInfo, fbody);
    } else {
      if (!eat(TK_EQ)) parseErrors++;
      rhs = parseExpr(0);
    }
    let root = ast_new_local(nameH, rhs, -1);
    while (eat(TK_COMMA)) {
      localCount++;
      const nh2 = getTokHash(pos);
      if (!eat(TK_IDENT)) parseErrors++;
      let rhs2: i32 = -1;
      if (peek() == TK_LPAREN) {
        const pi2 = parseParams();
        if (!eat(TK_EQ)) parseErrors++;
        const fb2 = parseExpr(0);
        rhs2 = ast_new_func((pi2 >> 24) & 0xFF, pi2, fb2);
      } else {
        if (!eat(TK_EQ)) parseErrors++;
        rhs2 = parseExpr(0);
      }
      root = ast_new_local(nh2, rhs2, root);
    }
    if (!eat(TK_SEMI)) parseErrors++;
    const body = parseExpr(0);
    return ast_new_local(nameH, root, body);
  }

  if (k == TK_IF) {
    pos++;
    const cond = parseExpr(0);
    if (!eat(TK_THEN)) parseErrors++;
    const tExpr = parseExpr(0);
    let eExpr: i32 = -1;
    if (eat(TK_ELSE)) {
      eExpr = parseExpr(0);
    }
    return ast_new_if(cond, tExpr, eExpr);
  }

  if (k == TK_FUNCTION) {
    pos++;
    const pInfo = parseParams();
    const body = parseExpr(0);
    return ast_new_func((pInfo >> 24) & 0xFF, pInfo, body);
  }

  if (k == TK_ASSERT) {
    pos++;
    const cond = parseExpr(0);
    if (eat(TK_COLON)) {
      const _msg = parseExpr(0);
    }
    if (!eat(TK_SEMI)) parseErrors++;
    const body = parseExpr(0);
    return ast_new_if(cond, body, ast_new_lit(0, 0));
  }

  if (k == TK_ERROR) {
    pos++;
    return ast_new_binop(TK_ERROR, parseExpr(0), -1);
  }

  if (k == TK_IMPORT || k == TK_IMPORTSTR) {
    pos++;
    return ast_new_lit(k, getTokHash(pos++));
  }

  let lhs = parseUnary();
  while (true) {
    const op = peek();
    const prec = getBinPrec(op);
    if (prec <= minPrec) break;
    pos++;
    const rhs = parseExpr(prec);
    lhs = ast_new_binop(op, lhs, rhs);
  }
  return lhs;
}

export function parseJsonnetProgram(): i32 {
  pos = 0;
  parseErrors = 0;
  plusMergeCount = 0;
  compCount = 0;
  localCount = 0;
  const root = parseExpr(0);
  if (peek() != TK_EOF) parseErrors++;
  return root;
}
