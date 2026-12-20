module parser;

import lexer;
import ast;

@nogc nothrow:

struct Parser {
    const(LexerState)* lex;
    AstArena* arena;
    int pos;
    int parseErrors;
}

private const(Token) peek(const(Parser)* p, int offset = 0) {
    int idx = p.pos + offset;
    if (idx >= p.lex.count) return p.lex.tokens[p.lex.count - 1];
    return p.lex.tokens[idx];
}

private const(Token) advance(Parser* p) {
    const(Token) t = peek(p);
    if (p.pos < p.lex.count - 1) p.pos++;
    return t;
}

private bool check(const(Parser)* p, TokKind k) {
    return peek(p).kind == k;
}

private bool match(Parser* p, TokKind k) {
    if (check(p, k)) {
        advance(p);
        return true;
    }
    return false;
}

private bool expect(Parser* p, TokKind k) {
    if (match(p, k)) return true;
    p.parseErrors++;
    return false;
}

private void getBinBP(TokKind k, out int lbp, out int rbp) {
    switch (k) {
        case TokKind.KW_OR: lbp = 1; rbp = 2; return;
        case TokKind.KW_AND: lbp = 3; rbp = 4; return;
        case TokKind.LT:
        case TokKind.GT:
        case TokKind.LE:
        case TokKind.GE:
        case TokKind.NE:
        case TokKind.EQ: lbp = 5; rbp = 6; return;
        case TokKind.PIPE: lbp = 7; rbp = 8; return;
        case TokKind.TILDE: lbp = 9; rbp = 10; return;
        case TokKind.AMP: lbp = 11; rbp = 12; return;
        case TokKind.SHL:
        case TokKind.SHR: lbp = 13; rbp = 14; return;
        case TokKind.DOTDOT: lbp = 16; rbp = 15; return; // right-associative
        case TokKind.PLUS:
        case TokKind.MINUS: lbp = 17; rbp = 18; return;
        case TokKind.STAR:
        case TokKind.SLASH:
        case TokKind.IDIV:
        case TokKind.PERCENT: lbp = 19; rbp = 20; return;
        case TokKind.CARET: lbp = 24; rbp = 23; return; // right-associative
        default: lbp = 0; rbp = 0; return;
    }
}

private bool isBlockEnd(TokKind k) {
    return k == TokKind.EOF || k == TokKind.KW_END || k == TokKind.KW_ELSE ||
           k == TokKind.KW_ELSEIF || k == TokKind.KW_UNTIL;
}

private int parseTableCtor(Parser* p) {
    expect(p, TokKind.LBRACE);
    int tbl = newNode(p.arena, NodeKind.TABLE_CTOR);
    while (!check(p, TokKind.RBRACE) && !check(p, TokKind.EOF)) {
        int fld = newNode(p.arena, NodeKind.TABLE_FIELD);
        if (match(p, TokKind.LBRACKET)) {
            int key = parseExpr(p, 0);
            expect(p, TokKind.RBRACKET);
            expect(p, TokKind.ASSIGN);
            int val = parseExpr(p, 0);
            addChild(p.arena, fld, key);
            addChild(p.arena, fld, val);
        } else if (check(p, TokKind.IDENT) && peek(p, 1).kind == TokKind.ASSIGN) {
            auto id = advance(p);
            advance(p); // '='
            int val = parseExpr(p, 0);
            p.arena.nodes[fld].auxHash = id.identHash;
            addChild(p.arena, fld, val);
        } else {
            int val = parseExpr(p, 0);
            addChild(p.arena, fld, val);
        }
        addChild(p.arena, tbl, fld);
        if (!match(p, TokKind.COMMA) && !match(p, TokKind.SEMI)) break;
    }
    expect(p, TokKind.RBRACE);
    return tbl;
}

private int parseFuncBody(Parser* p, NodeKind kind) {
    int fn = newNode(p.arena, kind);
    expect(p, TokKind.LPAREN);
    p.arena.curFuncDepth++;
    pushBlock(p.arena);

    uint paramHash = 0;
    while (!check(p, TokKind.RPAREN) && !check(p, TokKind.EOF)) {
        if (match(p, TokKind.DOTDOTDOT)) {
            p.arena.nodes[fn].extra |= 1;
            break;
        }
        if (check(p, TokKind.IDENT)) {
            auto pt = advance(p);
            paramHash = (paramHash * 131u) ^ pt.identHash;
            declareLocal(p.arena);
        } else {
            p.parseErrors++;
            advance(p);
        }
        if (!match(p, TokKind.COMMA)) break;
    }
    p.arena.nodes[fn].auxHash = paramHash;
    expect(p, TokKind.RPAREN);

    int body = parseBlockBody(p);
    addChild(p.arena, fn, body);
    expect(p, TokKind.KW_END);

    popBlock(p.arena);
    p.arena.curFuncDepth--;
    return fn;
}

private int parseArgs(Parser* p, int callNode) {
    if (match(p, TokKind.LPAREN)) {
        while (!check(p, TokKind.RPAREN) && !check(p, TokKind.EOF)) {
            addChild(p.arena, callNode, parseExpr(p, 0));
            if (!match(p, TokKind.COMMA)) break;
        }
        expect(p, TokKind.RPAREN);
    } else if (check(p, TokKind.LBRACE)) {
        addChild(p.arena, callNode, parseTableCtor(p));
    } else if (check(p, TokKind.STRING) || check(p, TokKind.LONG_STRING)) {
        auto st = advance(p);
        int sn = newNode(p.arena, st.kind == TokKind.LONG_STRING ? NodeKind.LIT_LONGSTR : NodeKind.LIT_STR, st.bracketLevel, st.identHash, st.auxLen);
        addChild(p.arena, callNode, sn);
    } else {
        p.parseErrors++;
    }
    return callNode;
}

private int parsePrimary(Parser* p) {
    const(Token) t = peek(p);
    switch (t.kind) {
        case TokKind.NUMBER:
            advance(p);
            return newNode(p.arena, NodeKind.LIT_NUM, cast(ushort)t.identHash, 0, t.numBits);
        case TokKind.STRING:
            advance(p);
            return newNode(p.arena, NodeKind.LIT_STR, 0, t.identHash, t.auxLen);
        case TokKind.LONG_STRING:
            advance(p);
            return newNode(p.arena, NodeKind.LIT_LONGSTR, t.bracketLevel, t.identHash, t.auxLen);
        case TokKind.KW_TRUE:
            advance(p);
            return newNode(p.arena, NodeKind.LIT_BOOL, 1);
        case TokKind.KW_FALSE:
            advance(p);
            return newNode(p.arena, NodeKind.LIT_BOOL, 0);
        case TokKind.KW_NIL:
            advance(p);
            return newNode(p.arena, NodeKind.LIT_NIL);
        case TokKind.DOTDOTDOT:
            advance(p);
            return newNode(p.arena, NodeKind.VARARG);
        case TokKind.IDENT:
            advance(p);
            return newNode(p.arena, NodeKind.IDENT_REF, 0, t.identHash);
        case TokKind.LPAREN:
            advance(p);
            int inner = parseExpr(p, 0);
            expect(p, TokKind.RPAREN);
            return inner;
        case TokKind.LBRACE:
            return parseTableCtor(p);
        case TokKind.KW_FUNCTION:
            advance(p);
            return parseFuncBody(p, NodeKind.FUNC_EXPR);
        default:
            p.parseErrors++;
            advance(p);
            return newNode(p.arena, NodeKind.LIT_NIL);
    }
}

private int parseSuffixed(Parser* p) {
    int expr = parsePrimary(p);
    while (true) {
        if (match(p, TokKind.DOT)) {
            uint fh = 0;
            if (check(p, TokKind.IDENT)) fh = advance(p).identHash;
            else p.parseErrors++;
            int node = newNode(p.arena, NodeKind.FIELD_EXPR, 0, fh);
            addChild(p.arena, node, expr);
            expr = node;
        } else if (match(p, TokKind.LBRACKET)) {
            int idx = parseExpr(p, 0);
            expect(p, TokKind.RBRACKET);
            int node = newNode(p.arena, NodeKind.INDEX_EXPR);
            addChild(p.arena, node, expr);
            addChild(p.arena, node, idx);
            expr = node;
        } else if (match(p, TokKind.COLON)) {
            uint mh = 0;
            if (check(p, TokKind.IDENT)) mh = advance(p).identHash;
            else p.parseErrors++;
            int node = newNode(p.arena, NodeKind.METHOD_CALL, 0, mh);
            addChild(p.arena, node, expr);
            expr = parseArgs(p, node);
        } else if (check(p, TokKind.LPAREN) || check(p, TokKind.LBRACE) || check(p, TokKind.STRING) || check(p, TokKind.LONG_STRING)) {
            int node = newNode(p.arena, NodeKind.CALL_EXPR);
            addChild(p.arena, node, expr);
            expr = parseArgs(p, node);
        } else {
            break;
        }
    }
    return expr;
}

int parseExpr(Parser* p, int minBP) {
    int lhs;
    const(Token) t = peek(p);
    if (t.kind == TokKind.MINUS || t.kind == TokKind.KW_NOT || t.kind == TokKind.HASH || t.kind == TokKind.TILDE) {
        advance(p);
        int rhs = parseExpr(p, 21); // unary binding power
        lhs = newNode(p.arena, NodeKind.UNARY_OP, cast(ushort)t.kind);
        addChild(p.arena, lhs, rhs);
    } else {
        lhs = parseSuffixed(p);
    }

    while (true) {
        TokKind op = peek(p).kind;
        int lbp, rbp;
        getBinBP(op, lbp, rbp);
        if (lbp == 0 || lbp < minBP) break;
        advance(p);
        int rhs = parseExpr(p, rbp);
        int bin = newNode(p.arena, NodeKind.BIN_OP, cast(ushort)op);
        addChild(p.arena, bin, lhs);
        addChild(p.arena, bin, rhs);
        lhs = bin;
    }
    return lhs;
}

private void parseExprList(Parser* p, int parent) {
    addChild(p.arena, parent, parseExpr(p, 0));
    while (match(p, TokKind.COMMA)) {
        addChild(p.arena, parent, parseExpr(p, 0));
    }
}

private int parseStmt(Parser* p) {
    while (match(p, TokKind.SEMI)) {}
    if (isBlockEnd(peek(p).kind)) return -1;

    const(Token) t = peek(p);
    switch (t.kind) {
        case TokKind.DBLCOLON:
            advance(p);
            uint lh = 0;
            if (check(p, TokKind.IDENT)) lh = advance(p).identHash;
            else p.parseErrors++;
            expect(p, TokKind.DBLCOLON);
            recordLabel(p.arena, lh);
            return newNode(p.arena, NodeKind.LABEL_STMT, 0, lh);

        case TokKind.KW_GOTO:
            advance(p);
            uint gh = 0;
            if (check(p, TokKind.IDENT)) gh = advance(p).identHash;
            else p.parseErrors++;
            recordGoto(p.arena, gh);
            return newNode(p.arena, NodeKind.GOTO_STMT, 0, gh);

        case TokKind.KW_BREAK:
            advance(p);
            return newNode(p.arena, NodeKind.BREAK_STMT);

        case TokKind.KW_RETURN:
            advance(p);
            int rn = newNode(p.arena, NodeKind.RETURN_STMT);
            if (!isBlockEnd(peek(p).kind) && !check(p, TokKind.SEMI)) {
                parseExprList(p, rn);
            }
            match(p, TokKind.SEMI);
            return rn;

        case TokKind.KW_DO:
            advance(p);
            pushBlock(p.arena);
            int dn = newNode(p.arena, NodeKind.DO_STMT);
            addChild(p.arena, dn, parseBlockBody(p));
            expect(p, TokKind.KW_END);
            popBlock(p.arena);
            return dn;

        case TokKind.KW_WHILE:
            advance(p);
            int wn = newNode(p.arena, NodeKind.WHILE_STMT);
            addChild(p.arena, wn, parseExpr(p, 0));
            expect(p, TokKind.KW_DO);
            pushBlock(p.arena);
            addChild(p.arena, wn, parseBlockBody(p));
            expect(p, TokKind.KW_END);
            popBlock(p.arena);
            return wn;

        case TokKind.KW_REPEAT:
            advance(p);
            pushBlock(p.arena);
            int rep = newNode(p.arena, NodeKind.REPEAT_STMT);
            addChild(p.arena, rep, parseBlockBody(p));
            expect(p, TokKind.KW_UNTIL);
            addChild(p.arena, rep, parseExpr(p, 0));
            popBlock(p.arena);
            return rep;

        case TokKind.KW_IF:
            advance(p);
            int ifn = newNode(p.arena, NodeKind.IF_STMT);
            addChild(p.arena, ifn, parseExpr(p, 0));
            expect(p, TokKind.KW_THEN);
            pushBlock(p.arena);
            addChild(p.arena, ifn, parseBlockBody(p));
            popBlock(p.arena);
            while (match(p, TokKind.KW_ELSEIF)) {
                addChild(p.arena, ifn, parseExpr(p, 0));
                expect(p, TokKind.KW_THEN);
                pushBlock(p.arena);
                addChild(p.arena, ifn, parseBlockBody(p));
                popBlock(p.arena);
            }
            if (match(p, TokKind.KW_ELSE)) {
                pushBlock(p.arena);
                addChild(p.arena, ifn, parseBlockBody(p));
                popBlock(p.arena);
            }
            expect(p, TokKind.KW_END);
            return ifn;

        case TokKind.KW_FOR:
            advance(p);
            if (!check(p, TokKind.IDENT)) {
                p.parseErrors++;
                return newNode(p.arena, NodeKind.BREAK_STMT);
            }
            auto v1 = advance(p);
            if (match(p, TokKind.ASSIGN)) {
                int fn = newNode(p.arena, NodeKind.FOR_NUM, 0, v1.identHash);
                addChild(p.arena, fn, parseExpr(p, 0));
                expect(p, TokKind.COMMA);
                addChild(p.arena, fn, parseExpr(p, 0));
                if (match(p, TokKind.COMMA)) addChild(p.arena, fn, parseExpr(p, 0));
                expect(p, TokKind.KW_DO);
                pushBlock(p.arena);
                declareLocal(p.arena);
                addChild(p.arena, fn, parseBlockBody(p));
                expect(p.arena ? p : p, TokKind.KW_END);
                popBlock(p.arena);
                return fn;
            } else {
                int fg = newNode(p.arena, NodeKind.FOR_GEN, 0, v1.identHash);
                int nvars = 1;
                while (match(p, TokKind.COMMA)) {
                    if (check(p, TokKind.IDENT)) { advance(p); nvars++; }
                    else p.parseErrors++;
                }
                expect(p, TokKind.KW_IN);
                parseExprList(p, fg);
                expect(p, TokKind.KW_DO);
                pushBlock(p.arena);
                for (int k = 0; k < nvars; k++) declareLocal(p.arena);
                addChild(p.arena, fg, parseBlockBody(p));
                expect(p, TokKind.KW_END);
                popBlock(p.arena);
                return fg;
            }

        case TokKind.KW_FUNCTION:
            advance(p);
            uint nh = 0;
            if (check(p, TokKind.IDENT)) nh = advance(p).identHash;
            else p.parseErrors++;
            while (match(p, TokKind.DOT)) {
                if (check(p, TokKind.IDENT)) nh = (nh * 131u) ^ advance(p).identHash;
            }
            if (match(p, TokKind.COLON)) {
                if (check(p, TokKind.IDENT)) nh = (nh * 131u) ^ advance(p).identHash;
            }
            int fd = parseFuncBody(p, NodeKind.FUNC_DEF);
            p.arena.nodes[fd].auxHash ^= nh;
            return fd;

        case TokKind.KW_LOCAL:
            advance(p);
            if (match(p, TokKind.KW_FUNCTION)) {
                uint lh2 = 0;
                if (check(p, TokKind.IDENT)) lh2 = advance(p).identHash;
                else p.parseErrors++;
                declareLocal(p.arena);
                int lfd = parseFuncBody(p, NodeKind.FUNC_DEF);
                p.arena.nodes[lfd].auxHash ^= lh2;
                p.arena.nodes[lfd].extra |= 2; // local function flag
                return lfd;
            } else {
                int ld = newNode(p.arena, NodeKind.LOCAL_DECL);
                int nLoc = 0;
                while (true) {
                    if (check(p, TokKind.IDENT)) {
                        auto id = advance(p);
                        p.arena.nodes[ld].auxHash ^= id.identHash;
                        nLoc++;
                        // Lua 5.4 local variable attribute: <const> or <close>
                        if (match(p, TokKind.LT)) {
                            if (check(p, TokKind.IDENT)) {
                                auto attr = advance(p);
                                p.arena.nodes[ld].extra ^= cast(int)attr.identHash;
                            }
                            expect(p, TokKind.GT);
                        }
                    } else {
                        p.parseErrors++;
                    }
                    if (!match(p, TokKind.COMMA)) break;
                }
                if (match(p, TokKind.ASSIGN)) {
                    parseExprList(p, ld);
                }
                for (int k = 0; k < nLoc; k++) declareLocal(p.arena);
                return ld;
            }

        default:
            int lhs = parseSuffixed(p);
            if (check(p, TokKind.COMMA) || check(p, TokKind.ASSIGN)) {
                int asgn = newNode(p.arena, NodeKind.ASSIGN);
                addChild(p.arena, asgn, lhs);
                while (match(p, TokKind.COMMA)) {
                    addChild(p.arena, asgn, parseSuffixed(p));
                }
                expect(p, TokKind.ASSIGN);
                parseExprList(p, asgn);
                return asgn;
            }
            return lhs;
    }
}

int parseBlockBody(Parser* p) {
    int blk = newNode(p.arena, NodeKind.BLOCK);
    while (!isBlockEnd(peek(p).kind)) {
        int st = parseStmt(p);
        if (st >= 0) addChild(p.arena, blk, st);
        else break;
    }
    return blk;
}

int parseLua54(const(LexerState)* lex, AstArena* arena) {
    arenaReset(arena);
    Parser p = Parser(lex, arena, 0, 0);
    pushBlock(arena);
    int root = parseBlockBody(&p);
    if (!check(&p, TokKind.EOF)) {
        p.parseErrors++;
    }
    popBlock(arena);
    resolveGotos(arena);
    return p.parseErrors;
}
