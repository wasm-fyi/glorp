module parser;

import types;

struct Parser {
    uint pos;
    int braceDepth; // for multiline inside (), [], {}
}

Token peek(Parser* p, uint ahead = 0) @nogc nothrow {
    uint idx = p.pos + ahead;
    if (idx >= gHcl.tokCount) return gHcl.tokens[gHcl.tokCount - 1];
    return gHcl.tokens[idx];
}

void skipNewlines(Parser* p) @nogc nothrow {
    while (p.pos < gHcl.tokCount && gHcl.tokens[p.pos].kind == TokKind.Newline) {
        p.pos++;
    }
}

Token consume(Parser* p) @nogc nothrow {
    Token t = peek(p);
    if (p.pos + 1 < gHcl.tokCount) p.pos++;
    return t;
}

bool match(Parser* p, TokKind k) @nogc nothrow {
    if (peek(p).kind == k) {
        consume(p);
        return true;
    }
    return false;
}

int allocExpr(ExprKind k, uint line) @nogc nothrow {
    if (gHcl.exprCount >= MAX_EXPRS) return -1;
    int idx = gHcl.exprCount++;
    ExprNode* e = &gHcl.exprs[idx];
    memset(e, 0, ExprNode.sizeof);
    e.kind = k;
    e.line = line;
    e.left = -1;
    e.right = -1;
    e.third = -1;
    e.fourth = -1;
    return idx;
}

int appendListItems(const(int)* items, int count) @nogc nothrow {
    if (count <= 0) return 0;
    if (gHcl.listCount + count > MAX_LIST_ITEMS) return 0;
    int start = gHcl.listCount;
    memcpy(gHcl.listItems + start, items, count * int.sizeof);
    gHcl.listCount += count;
    return start;
}

int parseExpr(Parser* p) @nogc nothrow;

int parseTemplateParts(Parser* p, bool stopOnElseOrEndif, bool stopOnEndfor, bool* hitElse) @nogc nothrow {
    int[128] parts;
    int partCount = 0;

    while (p.pos < gHcl.tokCount) {
        Token t = peek(p);
        if (t.kind == TokKind.TplEnd || t.kind == TokKind.Eof) {
            if (!stopOnElseOrEndif && !stopOnEndfor) consume(p);
            break;
        }
        if (t.kind == TokKind.TplLit) {
            consume(p);
            int e = allocExpr(ExprKind.String, t.line);
            if (e >= 0) {
                gHcl.exprs[e].strSpan = Span(t.off, t.len);
                if (partCount < 128) parts[partCount++] = e;
            }
            continue;
        }
        if (t.kind == TokKind.TplOpen) {
            consume(p);
            skipNewlines(p);
            int sub = parseExpr(p);
            skipNewlines(p);
            match(p, TokKind.TplClose);
            if (sub >= 0 && partCount < 128) parts[partCount++] = sub;
            continue;
        }
        if (t.kind == TokKind.TplDirOpen) {
            Token next1 = peek(p, 1);
            if (stopOnElseOrEndif && (next1.kind == TokKind.KwElse || next1.kind == TokKind.KwEndif)) {
                if (next1.kind == TokKind.KwElse && hitElse !is null) {
                    *hitElse = true;
                }
                consume(p); // TplDirOpen
                consume(p); // else/endif
                skipNewlines(p);
                match(p, TokKind.TplClose);
                break;
            }
            if (stopOnEndfor && next1.kind == TokKind.KwEndfor) {
                consume(p); // TplDirOpen
                consume(p); // endfor
                skipNewlines(p);
                match(p, TokKind.TplClose);
                break;
            }
            consume(p); // TplDirOpen
            Token dirKw = consume(p);
            if (dirKw.kind == TokKind.KwIf) {
                int cond = parseExpr(p);
                match(p, TokKind.TplClose);
                bool hasElse = false;
                int thenBody = parseTemplateParts(p, true, false, &hasElse);
                int elseBody = -1;
                if (hasElse) {
                    bool dummy = false;
                    elseBody = parseTemplateParts(p, true, false, &dummy);
                }
                int e = allocExpr(ExprKind.TplIf, dirKw.line);
                if (e >= 0) {
                    gHcl.exprs[e].left = cond;
                    gHcl.exprs[e].right = thenBody;
                    gHcl.exprs[e].third = elseBody;
                    if (partCount < 128) parts[partCount++] = e;
                }
                continue;
            } else if (dirKw.kind == TokKind.KwFor) {
                Span kVar = Span(0, 0);
                Span vVar = Span(0, 0);
                Token t1 = consume(p);
                if (match(p, TokKind.Comma)) {
                    Token t2 = consume(p);
                    kVar = Span(t1.off, t1.len);
                    vVar = Span(t2.off, t2.len);
                } else {
                    vVar = Span(t1.off, t1.len);
                }
                match(p, TokKind.KwIn);
                int colExpr = parseExpr(p);
                match(p, TokKind.TplClose);
                bool dummy = false;
                int loopBody = parseTemplateParts(p, false, true, &dummy);
                int e = allocExpr(ExprKind.TplFor, dirKw.line);
                if (e >= 0) {
                    gHcl.exprs[e].keyVar = kVar;
                    gHcl.exprs[e].valVar = vVar;
                    gHcl.exprs[e].left = colExpr;
                    gHcl.exprs[e].right = loopBody;
                    if (partCount < 128) parts[partCount++] = e;
                }
                continue;
            } else {
                while (p.pos < gHcl.tokCount && peek(p).kind != TokKind.TplClose && peek(p).kind != TokKind.TplEnd) {
                    consume(p);
                }
                match(p, TokKind.TplClose);
                continue;
            }
        }
        consume(p);
    }

    if (partCount == 1 && gHcl.exprs[parts[0]].kind == ExprKind.String) {
        return parts[0];
    }
    int tpl = allocExpr(ExprKind.Template, peek(p).line);
    if (tpl >= 0) {
        gHcl.exprs[tpl].listStart = appendListItems(&parts[0], partCount);
        gHcl.exprs[tpl].listCount = partCount;
    }
    return tpl;
}

int parseForExpr(Parser* p, bool isObject, uint line) @nogc nothrow {
    consume(p); // KwFor
    Span kVar = Span(0, 0);
    Span vVar = Span(0, 0);
    Token t1 = consume(p);
    if (match(p, TokKind.Comma)) {
        Token t2 = consume(p);
        kVar = Span(t1.off, t1.len);
        vVar = Span(t2.off, t2.len);
    } else {
        vVar = Span(t1.off, t1.len);
    }
    match(p, TokKind.KwIn);
    int colExpr = parseExpr(p);
    match(p, TokKind.Colon);
    skipNewlines(p);

    if (!isObject) {
        int valExpr = parseExpr(p);
        int condExpr = -1;
        skipNewlines(p);
        if (match(p, TokKind.KwIf)) {
            condExpr = parseExpr(p);
        }
        skipNewlines(p);
        match(p, TokKind.RBracket);
        int e = allocExpr(ExprKind.ForTuple, line);
        if (e >= 0) {
            gHcl.exprs[e].keyVar = kVar;
            gHcl.exprs[e].valVar = vVar;
            gHcl.exprs[e].left = colExpr;
            gHcl.exprs[e].right = valExpr;
            gHcl.exprs[e].fourth = condExpr;
        }
        return e;
    } else {
        int keyExpr = parseExpr(p);
        match(p, TokKind.FatArrow);
        skipNewlines(p);
        int valExpr = parseExpr(p);
        ubyte groupFlag = 0;
        if (match(p, TokKind.Ellipsis)) {
            groupFlag = 1;
        }
        int condExpr = -1;
        skipNewlines(p);
        if (match(p, TokKind.KwIf)) {
            condExpr = parseExpr(p);
        }
        skipNewlines(p);
        match(p, TokKind.RBrace);
        int e = allocExpr(ExprKind.ForObject, line);
        if (e >= 0) {
            gHcl.exprs[e].keyVar = kVar;
            gHcl.exprs[e].valVar = vVar;
            gHcl.exprs[e].left = colExpr;
            gHcl.exprs[e].third = keyExpr;
            gHcl.exprs[e].right = valExpr;
            gHcl.exprs[e].fourth = condExpr;
            gHcl.exprs[e].flags = groupFlag;
        }
        return e;
    }
}

int parsePrimary(Parser* p) @nogc nothrow {
    Token t = peek(p);
    switch (t.kind) {
        case TokKind.KwNull:
            consume(p);
            return allocExpr(ExprKind.Null, t.line);
        case TokKind.KwTrue:
            consume(p);
            {
                int e = allocExpr(ExprKind.Bool, t.line);
                if (e >= 0) gHcl.exprs[e].flags = 1;
                return e;
            }
        case TokKind.KwFalse:
            consume(p);
            {
                int e = allocExpr(ExprKind.Bool, t.line);
                if (e >= 0) gHcl.exprs[e].flags = 0;
                return e;
            }
        case TokKind.Number:
            consume(p);
            {
                int e = allocExpr(ExprKind.Number, t.line);
                if (e >= 0) {
                    gHcl.exprs[e].numVal = t.numVal;
                    gHcl.exprs[e].strSpan = Span(t.off, t.len);
                }
                return e;
            }
        case TokKind.QuotedLit:
        case TokKind.HeredocStart:
            consume(p);
            {
                bool dummy = false;
                return parseTemplateParts(p, false, false, &dummy);
            }
        case TokKind.Ident:
            consume(p);
            if (peek(p).kind == TokKind.LParen) {
                consume(p);
                int[64] args;
                int argc = 0;
                ubyte hasEllipsis = 0;
                skipNewlines(p);
                while (peek(p).kind != TokKind.RParen && peek(p).kind != TokKind.Eof) {
                    int arg = parseExpr(p);
                    if (match(p, TokKind.Ellipsis)) {
                        hasEllipsis = 1;
                    }
                    if (arg >= 0 && argc < 64) args[argc++] = arg;
                    skipNewlines(p);
                    if (!match(p, TokKind.Comma)) break;
                    skipNewlines(p);
                }
                match(p, TokKind.RParen);
                int e = allocExpr(ExprKind.FuncCall, t.line);
                if (e >= 0) {
                    gHcl.exprs[e].strSpan = Span(t.off, t.len);
                    gHcl.exprs[e].listStart = appendListItems(&args[0], argc);
                    gHcl.exprs[e].listCount = argc;
                    gHcl.exprs[e].flags = hasEllipsis;
                }
                return e;
            } else {
                int e = allocExpr(ExprKind.VarRef, t.line);
                if (e >= 0) gHcl.exprs[e].strSpan = Span(t.off, t.len);
                return e;
            }
        case TokKind.LParen:
            consume(p);
            skipNewlines(p);
            {
                int inner = parseExpr(p);
                skipNewlines(p);
                match(p, TokKind.RParen);
                return inner;
            }
        case TokKind.LBracket:
            consume(p);
            skipNewlines(p);
            if (peek(p).kind == TokKind.KwFor) {
                return parseForExpr(p, false, t.line);
            }
            {
                int[128] items;
                int count = 0;
                while (peek(p).kind != TokKind.RBracket && peek(p).kind != TokKind.Eof) {
                    int item = parseExpr(p);
                    if (item >= 0 && count < 128) items[count++] = item;
                    skipNewlines(p);
                    if (!match(p, TokKind.Comma)) break;
                    skipNewlines(p);
                }
                match(p, TokKind.RBracket);
                int e = allocExpr(ExprKind.Tuple, t.line);
                if (e >= 0) {
                    gHcl.exprs[e].listStart = appendListItems(&items[0], count);
                    gHcl.exprs[e].listCount = count;
                }
                return e;
            }
        case TokKind.LBrace:
            consume(p);
            skipNewlines(p);
            if (peek(p).kind == TokKind.KwFor) {
                return parseForExpr(p, true, t.line);
            }
            {
                ObjEntry[128] entries;
                int count = 0;
                while (peek(p).kind != TokKind.RBrace && peek(p).kind != TokKind.Eof) {
                    ObjEntry ent;
                    ent.keyExpr = -1;
                    ent.keyLit = Span(0, 0);
                    ent.valExpr = -1;

                    Token kt = peek(p);
                    if (kt.kind == TokKind.Ident &&
                        (peek(p, 1).kind == TokKind.Assign || peek(p, 1).kind == TokKind.Colon)) {
                        consume(p);
                        ent.keyLit = Span(kt.off, kt.len);
                    } else {
                        ent.keyExpr = parseExpr(p);
                        if (ent.keyExpr >= 0 && gHcl.exprs[ent.keyExpr].kind == ExprKind.String) {
                            ent.keyLit = gHcl.exprs[ent.keyExpr].strSpan;
                            ent.keyExpr = -1;
                        }
                    }
                    if (!match(p, TokKind.Assign)) {
                        match(p, TokKind.Colon);
                    }
                    skipNewlines(p);
                    ent.valExpr = parseExpr(p);
                    if (count < 128) entries[count++] = ent;
                    skipNewlines(p);
                    match(p, TokKind.Comma);
                    skipNewlines(p);
                }
                match(p, TokKind.RBrace);
                int e = allocExpr(ExprKind.Object, t.line);
                if (e >= 0) {
                    int start = gHcl.objCount;
                    if (start + count <= MAX_OBJ_PAIRS) {
                        memcpy(gHcl.objEntries + start, &entries[0], count * ObjEntry.sizeof);
                        gHcl.objCount += count;
                        gHcl.exprs[e].listStart = start;
                        gHcl.exprs[e].listCount = count;
                    }
                }
                return e;
            }
        default:
            consume(p);
            return allocExpr(ExprKind.Null, t.line);
    }
}

int parsePostfix(Parser* p) @nogc nothrow {
    int expr = parsePrimary(p);
    while (p.pos < gHcl.tokCount) {
        Token t = peek(p);
        if (t.kind == TokKind.Dot) {
            consume(p);
            Token attr = consume(p);
            int e = allocExpr(ExprKind.AttrAccess, attr.line);
            if (e >= 0) {
                gHcl.exprs[e].left = expr;
                gHcl.exprs[e].strSpan = Span(attr.off, attr.len);
            }
            expr = e;
            continue;
        }
        if (t.kind == TokKind.DotStar) {
            consume(p);
            int e = allocExpr(ExprKind.AttrSplat, t.line);
            if (e >= 0) gHcl.exprs[e].left = expr;
            expr = e;
            continue;
        }
        if (t.kind == TokKind.LBracket) {
            if (peek(p, 1).kind == TokKind.Star && peek(p, 2).kind == TokKind.RBracket) {
                consume(p);
                consume(p);
                consume(p);
                int e = allocExpr(ExprKind.FullSplat, t.line);
                if (e >= 0) gHcl.exprs[e].left = expr;
                expr = e;
                continue;
            }
            consume(p);
            skipNewlines(p);
            int idxExpr = parseExpr(p);
            skipNewlines(p);
            match(p, TokKind.RBracket);
            int e = allocExpr(ExprKind.IndexAccess, t.line);
            if (e >= 0) {
                gHcl.exprs[e].left = expr;
                gHcl.exprs[e].right = idxExpr;
            }
            expr = e;
            continue;
        }
        break;
    }
    return expr;
}

int parseUnary(Parser* p) @nogc nothrow {
    Token t = peek(p);
    if (t.kind == TokKind.Minus || t.kind == TokKind.Bang) {
        consume(p);
        int sub = parseUnary(p);
        int e = allocExpr(ExprKind.Unary, t.line);
        if (e >= 0) {
            gHcl.exprs[e].op = (t.kind == TokKind.Minus) ? OpCode.Neg : OpCode.Not;
            gHcl.exprs[e].left = sub;
        }
        return e;
    }
    return parsePostfix(p);
}

int precedence(TokKind k) @nogc nothrow {
    switch (k) {
        case TokKind.OrOr:    return 1;
        case TokKind.AndAnd:  return 2;
        case TokKind.Eq:
        case TokKind.Neq:     return 3;
        case TokKind.Lt:
        case TokKind.Le:
        case TokKind.Gt:
        case TokKind.Ge:      return 4;
        case TokKind.Plus:
        case TokKind.Minus:   return 5;
        case TokKind.Star:
        case TokKind.Slash:
        case TokKind.Percent: return 6;
        default:              return 0;
    }
}

OpCode tokToBinOp(TokKind k) @nogc nothrow {
    switch (k) {
        case TokKind.OrOr:    return OpCode.Or;
        case TokKind.AndAnd:  return OpCode.And;
        case TokKind.Eq:      return OpCode.Eq;
        case TokKind.Neq:     return OpCode.Neq;
        case TokKind.Lt:      return OpCode.Lt;
        case TokKind.Le:      return OpCode.Le;
        case TokKind.Gt:      return OpCode.Gt;
        case TokKind.Ge:      return OpCode.Ge;
        case TokKind.Plus:    return OpCode.Add;
        case TokKind.Minus:   return OpCode.Sub;
        case TokKind.Star:    return OpCode.Mul;
        case TokKind.Slash:   return OpCode.Div;
        case TokKind.Percent: return OpCode.Mod;
        default:              return OpCode.None;
    }
}

int parseBinary(Parser* p, int minPrec) @nogc nothrow {
    int lhs = parseUnary(p);
    while (true) {
        Token t = peek(p);
        int prec = precedence(t.kind);
        if (prec < minPrec) break;
        consume(p);
        skipNewlines(p);
        int rhs = parseBinary(p, prec + 1);
        int e = allocExpr(ExprKind.Binary, t.line);
        if (e >= 0) {
            gHcl.exprs[e].op = tokToBinOp(t.kind);
            gHcl.exprs[e].left = lhs;
            gHcl.exprs[e].right = rhs;
        }
        lhs = e;
    }
    return lhs;
}

int parseExpr(Parser* p) @nogc nothrow {
    int cond = parseBinary(p, 1);
    if (peek(p).kind == TokKind.Question) {
        Token q = consume(p);
        skipNewlines(p);
        int tExpr = parseExpr(p);
        skipNewlines(p);
        match(p, TokKind.Colon);
        skipNewlines(p);
        int fExpr = parseExpr(p);
        int e = allocExpr(ExprKind.Cond, q.line);
        if (e >= 0) {
            gHcl.exprs[e].left = cond;
            gHcl.exprs[e].right = tExpr;
            gHcl.exprs[e].third = fExpr;
        }
        return e;
    }
    return cond;
}

bool parseBody(Parser* p, bool stopOnRBrace, int* outAttrStart, int* outAttrCount, int* outChildStart, int* outChildCount) @nogc nothrow {
    AttrNode[128] localAttrs;
    int aCnt = 0;
    int[64] childBlockIndices;
    int cCnt = 0;

    while (p.pos < gHcl.tokCount) {
        skipNewlines(p);
        Token t = peek(p);
        if (t.kind == TokKind.Eof) break;
        if (stopOnRBrace && t.kind == TokKind.RBrace) {
            consume(p);
            break;
        }
        if (t.kind != TokKind.Ident) {
            consume(p);
            continue;
        }
        consume(p);
        if (match(p, TokKind.Assign)) {
            int valExpr = parseExpr(p);
            if (aCnt < 128) {
                localAttrs[aCnt].name = Span(t.off, t.len);
                localAttrs[aCnt].exprIdx = valExpr;
                localAttrs[aCnt].line = t.line;
                aCnt++;
            }
            if (peek(p).kind == TokKind.Newline) consume(p);
        } else {
            // Block: type [labels...] { body }
            if (gHcl.blockCount >= MAX_BLOCKS) return false;
            int bIdx = gHcl.blockCount++;
            BlockNode* b = &gHcl.blocks[bIdx];
            memset(b, 0, BlockNode.sizeof);
            b.blockType = Span(t.off, t.len);
            b.line = t.line;
            while (p.pos < gHcl.tokCount) {
                Token lt = peek(p);
                if (lt.kind == TokKind.LBrace || lt.kind == TokKind.Eof) break;
                if (lt.kind == TokKind.QuotedLit) {
                    consume(p);
                    int litExpr = parseTemplateParts(p, false, false, null);
                    if (litExpr >= 0 && b.labelCount < 3) {
                        b.labels[b.labelCount++] = gHcl.exprs[litExpr].strSpan;
                    }
                } else if (lt.kind == TokKind.Ident) {
                    consume(p);
                    if (b.labelCount < 3) {
                        b.labels[b.labelCount++] = Span(lt.off, lt.len);
                    }
                } else {
                    break;
                }
            }
            match(p, TokKind.LBrace);
            int caStart, caCnt, ccStart, ccCnt;
            if (!parseBody(p, true, &caStart, &caCnt, &ccStart, &ccCnt)) return false;
            b.attrStart = caStart;
            b.attrCount = caCnt;
            b.childStart = ccStart;
            b.childCount = ccCnt;
            if (cCnt < 64) childBlockIndices[cCnt++] = bIdx;
        }
    }

    int aStart = gHcl.attrCount;
    if (aCnt > 0 && aStart + aCnt <= MAX_ATTRS) {
        memcpy(gHcl.attrs + aStart, &localAttrs[0], aCnt * AttrNode.sizeof);
        gHcl.attrCount += aCnt;
    } else {
        aCnt = 0;
    }
    int cs = appendListItems(&childBlockIndices[0], cCnt);
    *outAttrStart = aStart;
    *outAttrCount = aCnt;
    *outChildStart = cs;
    *outChildCount = cCnt;
    return true;
}

bool parseHclDocument(int* rootAttrStart, int* rootAttrCount, int* rootChildStart, int* rootChildCount) @nogc nothrow {
    Parser p;
    p.pos = 0;
    p.braceDepth = 0;
    return parseBody(&p, false, rootAttrStart, rootAttrCount, rootChildStart, rootChildCount);
}
