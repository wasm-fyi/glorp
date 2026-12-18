#include "compiler.h"

typedef struct {
    const Token *toks;
    uint32_t count;
    uint32_t pos;
    bool error;
} Parser;

static inline const Token *peek(Parser *p) {
    return &p->toks[p->pos < p->count ? p->pos : p->count - 1];
}

static inline const Token *peek_at(Parser *p, uint32_t off) {
    uint32_t i = p->pos + off;
    return &p->toks[i < p->count ? i : p->count - 1];
}

static inline const Token *next_tok(Parser *p) {
    const Token *t = peek(p);
    if (p->pos + 1 < p->count) p->pos++;
    return t;
}

static inline bool match(Parser *p, TokenKind k) {
    if (peek(p)->kind == k) {
        next_tok(p);
        return true;
    }
    return false;
}

static inline bool expect(Parser *p, TokenKind k) {
    if (match(p, k)) return true;
    p->error = true;
    return false;
}

static inline bool is_type_start(TokenKind k) {
    return k == TOK_INT || k == TOK_CHAR || k == TOK_VOID;
}

static Expr *new_expr(ExprKind k) {
    Expr *e = (Expr *)glorp_calloc(1, sizeof(Expr));
    e->kind = k;
    return e;
}

static Stmt *new_stmt(StmtKind k) {
    Stmt *s = (Stmt *)glorp_calloc(1, sizeof(Stmt));
    s->kind = k;
    return s;
}

static Type *parse_type_spec(Parser *p) {
    Type *base = NULL;
    if (match(p, TOK_INT)) base = ty_new(TY_INT, NULL, 0);
    else if (match(p, TOK_CHAR)) base = ty_new(TY_CHAR, NULL, 0);
    else if (match(p, TOK_VOID)) base = ty_new(TY_VOID, NULL, 0);
    else { p->error = true; return ty_new(TY_INT, NULL, 0); }

    while (match(p, TOK_STAR)) {
        base = ty_new(TY_PTR, base, 0);
    }
    return base;
}

static Expr *parse_expr(Parser *p);
static Expr *parse_assign(Parser *p);
static Stmt *parse_stmt(Parser *p);
static Stmt *parse_block(Parser *p);

static Expr *parse_primary(Parser *p) {
    const Token *t = peek(p);
    if (t->kind == TOK_NUM) {
        next_tok(p);
        Expr *e = new_expr(EXPR_NUM);
        e->num = t->num;
        return e;
    }
    if (t->kind == TOK_IDENT) {
        next_tok(p);
        Expr *e = new_expr(EXPR_VAR);
        e->name = t->start;
        e->name_len = t->len;
        return e;
    }
    if (match(p, TOK_LPAREN)) {
        Expr *e = parse_expr(p);
        expect(p, TOK_RPAREN);
        return e;
    }
    p->error = true;
    return new_expr(EXPR_NUM);
}

static Expr *parse_postfix(Parser *p) {
    Expr *e = parse_primary(p);
    for (;;) {
        if (match(p, TOK_LPAREN)) {
            Expr *call = new_expr(EXPR_CALL);
            call->lhs = e;
            Expr *args_tmp[32];
            uint32_t nargs = 0;
            if (peek(p)->kind != TOK_RPAREN) {
                do {
                    if (nargs < 32) args_tmp[nargs++] = parse_assign(p);
                } while (match(p, TOK_COMMA));
            }
            expect(p, TOK_RPAREN);
            if (nargs > 0) {
                call->args = (Expr **)glorp_malloc(nargs * sizeof(Expr *));
                memcpy(call->args, args_tmp, nargs * sizeof(Expr *));
            }
            call->nargs = nargs;
            e = call;
        } else if (match(p, TOK_LBRACK)) {
            Expr *idx = new_expr(EXPR_INDEX);
            idx->lhs = e;
            idx->rhs = parse_expr(p);
            expect(p, TOK_RBRACK);
            e = idx;
        } else if (peek(p)->kind == TOK_INC || peek(p)->kind == TOK_DEC) {
            TokenKind op = next_tok(p)->kind;
            Expr *pf = new_expr(EXPR_POSTFIX);
            pf->op = op;
            pf->lhs = e;
            e = pf;
        } else {
            break;
        }
    }
    return e;
}

static Expr *parse_unary(Parser *p) {
    TokenKind k = peek(p)->kind;
    if (k == TOK_SIZEOF) {
        next_tok(p);
        Expr *e = new_expr(EXPR_SIZEOF);
        if (peek(p)->kind == TOK_LPAREN && is_type_start(peek_at(p, 1)->kind)) {
            next_tok(p);
            e->sizeof_ty = parse_type_spec(p);
            expect(p, TOK_RPAREN);
        } else {
            e->lhs = parse_unary(p);
        }
        return e;
    }
    if (k == TOK_AMP) {
        next_tok(p);
        Expr *e = new_expr(EXPR_ADDR);
        e->lhs = parse_unary(p);
        return e;
    }
    if (k == TOK_STAR) {
        next_tok(p);
        Expr *e = new_expr(EXPR_DEREF);
        e->lhs = parse_unary(p);
        return e;
    }
    if (k == TOK_PLUS || k == TOK_MINUS || k == TOK_BANG || k == TOK_TILDE || k == TOK_INC || k == TOK_DEC) {
        next_tok(p);
        Expr *e = new_expr(EXPR_UNARY);
        e->op = k;
        e->lhs = parse_unary(p);
        return e;
    }
    return parse_postfix(p);
}

static int bin_prec(TokenKind k) {
    switch (k) {
        case TOK_STAR: case TOK_SLASH: case TOK_PERCENT: return 10;
        case TOK_PLUS: case TOK_MINUS: return 9;
        case TOK_SHL: case TOK_SHR: return 8;
        case TOK_LT: case TOK_LE: case TOK_GT: case TOK_GE: return 7;
        case TOK_EQ: case TOK_NE: return 6;
        case TOK_AMP: return 5;
        case TOK_CARET: return 4;
        case TOK_PIPE: return 3;
        case TOK_ANDAND: return 2;
        case TOK_OROR: return 1;
        default: return 0;
    }
}

static Expr *parse_binary(Parser *p, int min_prec) {
    Expr *lhs = parse_unary(p);
    for (;;) {
        TokenKind op = peek(p)->kind;
        int prec = bin_prec(op);
        if (prec < min_prec || prec == 0) break;
        next_tok(p);
        Expr *rhs = parse_binary(p, prec + 1);
        Expr *b = new_expr(EXPR_BINARY);
        b->op = op;
        b->lhs = lhs;
        b->rhs = rhs;
        lhs = b;
    }
    return lhs;
}

static Expr *parse_ternary(Parser *p) {
    Expr *cond = parse_binary(p, 1);
    if (match(p, TOK_QMARK)) {
        Expr *t = parse_expr(p);
        expect(p, TOK_COLON);
        Expr *f = parse_ternary(p);
        Expr *e = new_expr(EXPR_TERNARY);
        e->lhs = cond;
        e->rhs = t;
        e->third = f;
        return e;
    }
    return cond;
}

static bool is_assign_op(TokenKind k) {
    switch (k) {
        case TOK_ASSIGN:
        case TOK_PLUS_EQ: case TOK_MINUS_EQ:
        case TOK_STAR_EQ: case TOK_SLASH_EQ: case TOK_PERCENT_EQ:
        case TOK_AMP_EQ: case TOK_PIPE_EQ: case TOK_CARET_EQ:
        case TOK_SHL_EQ: case TOK_SHR_EQ:
            return true;
        default:
            return false;
    }
}

static Expr *parse_assign(Parser *p) {
    Expr *lhs = parse_ternary(p);
    if (is_assign_op(peek(p)->kind)) {
        TokenKind op = next_tok(p)->kind;
        Expr *rhs = parse_assign(p);
        Expr *a = new_expr(EXPR_ASSIGN);
        a->op = op;
        a->lhs = lhs;
        a->rhs = rhs;
        return a;
    }
    return lhs;
}

static Expr *parse_expr(Parser *p) {
    return parse_assign(p);
}

static Stmt *parse_vardecl(Parser *p, bool consume_semi) {
    Type *ty = parse_type_spec(p);
    const Token *id = peek(p);
    if (id->kind != TOK_IDENT) {
        p->error = true;
        return new_stmt(STMT_EMPTY);
    }
    next_tok(p);

    if (match(p, TOK_LBRACK)) {
        const Token *n = peek(p);
        if (n->kind != TOK_NUM || n->num <= 0) {
            p->error = true;
            return new_stmt(STMT_EMPTY);
        }
        next_tok(p);
        expect(p, TOK_RBRACK);
        ty = ty_new(TY_ARRAY, ty, (uint32_t)n->num);
    }

    Stmt *s = new_stmt(STMT_VARDECL);
    s->var_name = id->start;
    s->var_name_len = id->len;
    s->var_type = ty;
    if (match(p, TOK_ASSIGN)) {
        s->var_init = parse_assign(p);
    }
    if (consume_semi) expect(p, TOK_SEMI);
    return s;
}

static Stmt *parse_block(Parser *p) {
    expect(p, TOK_LBRACE);
    Stmt *blk = new_stmt(STMT_BLOCK);
    Stmt **items = NULL;
    uint32_t cnt = 0, cap = 0;

    while (peek(p)->kind != TOK_RBRACE && peek(p)->kind != TOK_EOF && !p->error) {
        Stmt *st = parse_stmt(p);
        if (cnt == cap) {
            cap = cap ? cap * 2 : 16;
            items = (Stmt **)glorp_realloc(items, cap * sizeof(Stmt *));
        }
        items[cnt++] = st;
    }
    expect(p, TOK_RBRACE);
    blk->stmts = items;
    blk->nstmts = cnt;
    return blk;
}

static Stmt *parse_stmt(Parser *p) {
    TokenKind k = peek(p)->kind;
    if (k == TOK_LBRACE) return parse_block(p);
    if (k == TOK_SEMI) { next_tok(p); return new_stmt(STMT_EMPTY); }
    if (is_type_start(k)) return parse_vardecl(p, true);

    if (match(p, TOK_IF)) {
        Stmt *s = new_stmt(STMT_IF);
        expect(p, TOK_LPAREN);
        s->cond = parse_expr(p);
        expect(p, TOK_RPAREN);
        s->then_br = parse_stmt(p);
        if (match(p, TOK_ELSE)) s->else_br = parse_stmt(p);
        return s;
    }
    if (match(p, TOK_WHILE)) {
        Stmt *s = new_stmt(STMT_WHILE);
        expect(p, TOK_LPAREN);
        s->cond = parse_expr(p);
        expect(p, TOK_RPAREN);
        s->body = parse_stmt(p);
        return s;
    }
    if (match(p, TOK_DO)) {
        Stmt *s = new_stmt(STMT_DOWHILE);
        s->body = parse_stmt(p);
        expect(p, TOK_WHILE);
        expect(p, TOK_LPAREN);
        s->cond = parse_expr(p);
        expect(p, TOK_RPAREN);
        expect(p, TOK_SEMI);
        return s;
    }
    if (match(p, TOK_FOR)) {
        Stmt *s = new_stmt(STMT_FOR);
        expect(p, TOK_LPAREN);
        if (peek(p)->kind != TOK_SEMI) {
            if (is_type_start(peek(p)->kind)) {
                s->init_stmt = parse_vardecl(p, true);
            } else {
                s->init_expr = parse_expr(p);
                expect(p, TOK_SEMI);
            }
        } else {
            next_tok(p);
        }
        if (peek(p)->kind != TOK_SEMI) {
            s->cond = parse_expr(p);
        }
        expect(p, TOK_SEMI);
        if (peek(p)->kind != TOK_RPAREN) {
            s->step_expr = parse_expr(p);
        }
        expect(p, TOK_RPAREN);
        s->body = parse_stmt(p);
        return s;
    }
    if (match(p, TOK_BREAK)) {
        expect(p, TOK_SEMI);
        return new_stmt(STMT_BREAK);
    }
    if (match(p, TOK_CONTINUE)) {
        expect(p, TOK_SEMI);
        return new_stmt(STMT_CONTINUE);
    }
    if (match(p, TOK_RETURN)) {
        Stmt *s = new_stmt(STMT_RETURN);
        if (peek(p)->kind != TOK_SEMI) {
            s->expr = parse_expr(p);
        }
        expect(p, TOK_SEMI);
        return s;
    }

    Stmt *s = new_stmt(STMT_EXPR);
    s->expr = parse_expr(p);
    expect(p, TOK_SEMI);
    return s;
}

static int32_t parse_const_int(Parser *p) {
    bool neg = false;
    if (match(p, TOK_MINUS)) neg = true;
    else match(p, TOK_PLUS);
    const Token *t = peek(p);
    if (t->kind != TOK_NUM) { p->error = true; return 0; }
    next_tok(p);
    return neg ? -t->num : t->num;
}

Program *mc_parse(const TokenList *tl) {
    Parser p;
    p.toks = tl->tokens;
    p.count = tl->count;
    p.pos = 0;
    p.error = false;

    Program *prog = (Program *)glorp_calloc(1, sizeof(Program));
    uint32_t gcap = 0, fcap = 0;

    while (peek(&p)->kind != TOK_EOF && !p.error) {
        Type *ty = parse_type_spec(&p);
        const Token *name = peek(&p);
        if (name->kind != TOK_IDENT) { p.error = true; break; }
        next_tok(&p);

        if (match(&p, TOK_LPAREN)) {
            /* Function declaration / definition */
            if (prog->nfuncs == fcap) {
                fcap = fcap ? fcap * 2 : 16;
                prog->funcs = (FuncDecl *)glorp_realloc(prog->funcs, fcap * sizeof(FuncDecl));
            }
            FuncDecl *fn = &prog->funcs[prog->nfuncs++];
            memset(fn, 0, sizeof(*fn));
            fn->name = name->start;
            fn->name_len = name->len;
            fn->ret_type = ty;

            ParamDecl ptmp[16];
            uint32_t np = 0;
            if (peek(&p)->kind != TOK_RPAREN) {
                if (peek(&p)->kind == TOK_VOID && peek_at(&p, 1)->kind == TOK_RPAREN) {
                    next_tok(&p);
                } else {
                    do {
                        Type *pty = parse_type_spec(&p);
                        const Token *pid = peek(&p);
                        if (pid->kind != TOK_IDENT) { p.error = true; break; }
                        next_tok(&p);
                        /* Array param decays to pointer */
                        if (match(&p, TOK_LBRACK)) {
                            if (peek(&p)->kind == TOK_NUM) next_tok(&p);
                            expect(&p, TOK_RBRACK);
                            pty = ty_new(TY_PTR, pty, 0);
                        }
                        if (np < 16) {
                            ptmp[np].name = pid->start;
                            ptmp[np].name_len = pid->len;
                            ptmp[np].type = pty;
                            ptmp[np].sym = NULL;
                            np++;
                        }
                    } while (match(&p, TOK_COMMA));
                }
            }
            expect(&p, TOK_RPAREN);
            if (np > 0) {
                fn->params = (ParamDecl *)glorp_malloc(np * sizeof(ParamDecl));
                memcpy(fn->params, ptmp, np * sizeof(ParamDecl));
            }
            fn->nparams = np;

            if (peek(&p)->kind == TOK_LBRACE) {
                fn->body = parse_block(&p);
            } else {
                expect(&p, TOK_SEMI);
                fn->body = NULL;
            }
        } else {
            /* Global variable or array */
            if (match(&p, TOK_LBRACK)) {
                const Token *n = peek(&p);
                if (n->kind != TOK_NUM || n->num <= 0) { p.error = true; break; }
                next_tok(&p);
                expect(&p, TOK_RBRACK);
                ty = ty_new(TY_ARRAY, ty, (uint32_t)n->num);
            }
            if (prog->nglobals == gcap) {
                gcap = gcap ? gcap * 2 : 16;
                prog->globals = (GlobalDecl *)glorp_realloc(prog->globals, gcap * sizeof(GlobalDecl));
            }
            GlobalDecl *gd = &prog->globals[prog->nglobals++];
            memset(gd, 0, sizeof(*gd));
            gd->name = name->start;
            gd->name_len = name->len;
            gd->type = ty;

            if (match(&p, TOK_ASSIGN)) {
                gd->has_init = true;
                if (ty->kind == TY_ARRAY) {
                    expect(&p, TOK_LBRACE);
                    int32_t *vals = (int32_t *)glorp_calloc(ty->arr_len, sizeof(int32_t));
                    uint32_t cnt = 0;
                    if (peek(&p)->kind != TOK_RBRACE) {
                        do {
                            int32_t v = parse_const_int(&p);
                            if (cnt < ty->arr_len) vals[cnt++] = v;
                        } while (match(&p, TOK_COMMA));
                    }
                    expect(&p, TOK_RBRACE);
                    gd->arr_init = vals;
                    gd->arr_init_len = cnt;
                } else {
                    gd->init_val = parse_const_int(&p);
                }
            }
            expect(&p, TOK_SEMI);
        }
    }

    if (p.error) return NULL;
    return prog;
}
