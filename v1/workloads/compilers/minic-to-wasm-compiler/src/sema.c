#include "compiler.h"

typedef struct Scope {
    Symbol *head;
    struct Scope *parent;
} Scope;

typedef struct {
    Scope *cur_scope;
    FuncDecl *cur_fn;
    Symbol **fn_locals;
    uint32_t n_fn_locals;
    uint32_t cap_fn_locals;
    uint32_t loop_depth;
    bool error;
} Sema;

static void push_scope(Sema *s) {
    Scope *sc = (Scope *)glorp_calloc(1, sizeof(Scope));
    sc->parent = s->cur_scope;
    s->cur_scope = sc;
}

static void pop_scope(Sema *s) {
    if (s->cur_scope) s->cur_scope = s->cur_scope->parent;
}

static Symbol *find_sym_in_scope(Scope *sc, const char *name, uint32_t len) {
    for (Symbol *sym = sc->head; sym; sym = sym->next_in_scope) {
        if (sym->name_len == len && memcmp(sym->name, name, len) == 0) return sym;
    }
    return NULL;
}

static Symbol *lookup_sym(Sema *s, const char *name, uint32_t len) {
    for (Scope *sc = s->cur_scope; sc; sc = sc->parent) {
        Symbol *found = find_sym_in_scope(sc, name, len);
        if (found) return found;
    }
    return NULL;
}

static Symbol *define_sym(Sema *s, const char *name, uint32_t len, SymKind kind, Type *ty) {
    Symbol *sym = (Symbol *)glorp_calloc(1, sizeof(Symbol));
    sym->name = name;
    sym->name_len = len;
    sym->kind = kind;
    sym->type = ty;
    sym->next_in_scope = s->cur_scope->head;
    s->cur_scope->head = sym;
    return sym;
}

static void record_fn_local(Sema *s, Symbol *sym) {
    if (s->n_fn_locals == s->cap_fn_locals) {
        s->cap_fn_locals = s->cap_fn_locals ? s->cap_fn_locals * 2 : 32;
        s->fn_locals = (Symbol **)glorp_realloc(s->fn_locals, s->cap_fn_locals * sizeof(Symbol *));
    }
    s->fn_locals[s->n_fn_locals++] = sym;
}

static Type *sema_expr(Sema *s, Expr *e);

static Type *sema_expr(Sema *s, Expr *e) {
    if (!e || s->error) return ty_new(TY_INT, NULL, 0);

    switch (e->kind) {
        case EXPR_NUM:
            e->type = ty_new(TY_INT, NULL, 0);
            return e->type;

        case EXPR_VAR: {
            Symbol *sym = lookup_sym(s, e->name, e->name_len);
            if (!sym) { s->error = true; return ty_new(TY_INT, NULL, 0); }
            e->sym = sym;
            e->type = sym->type;
            return e->type;
        }

        case EXPR_ADDR: {
            Type *t = sema_expr(s, e->lhs);
            if (e->lhs->kind == EXPR_VAR && e->lhs->sym) {
                e->lhs->sym->addr_taken = true;
            }
            e->type = ty_new(TY_PTR, t, 0);
            return e->type;
        }

        case EXPR_DEREF: {
            Type *t = sema_expr(s, e->lhs);
            if (!ty_is_ptr_like(t)) { s->error = true; return ty_new(TY_INT, NULL, 0); }
            e->type = t->base;
            return e->type;
        }

        case EXPR_INDEX: {
            Type *lt = sema_expr(s, e->lhs);
            sema_expr(s, e->rhs);
            if (!ty_is_ptr_like(lt)) { s->error = true; return ty_new(TY_INT, NULL, 0); }
            e->type = lt->base;
            return e->type;
        }

        case EXPR_SIZEOF: {
            uint32_t sz = 4;
            if (e->sizeof_ty) {
                sz = e->sizeof_ty->size;
            } else {
                Type *t = sema_expr(s, e->lhs);
                sz = t->size;
            }
            /* Fold sizeof directly into compile-time constant */
            e->kind = EXPR_NUM;
            e->num = (int32_t)sz;
            e->type = ty_new(TY_INT, NULL, 0);
            return e->type;
        }

        case EXPR_UNARY: {
            Type *t = sema_expr(s, e->lhs);
            if ((e->op == TOK_MINUS || e->op == TOK_PLUS || e->op == TOK_TILDE || e->op == TOK_BANG)
                && e->lhs->kind == EXPR_NUM) {
                int32_t v = e->lhs->num;
                if (e->op == TOK_MINUS) v = -v;
                else if (e->op == TOK_TILDE) v = ~v;
                else if (e->op == TOK_BANG) v = !v;
                e->kind = EXPR_NUM;
                e->num = v;
                e->type = ty_new(TY_INT, NULL, 0);
                return e->type;
            }
            e->type = (e->op == TOK_INC || e->op == TOK_DEC) ? t : ty_new(TY_INT, NULL, 0);
            return e->type;
        }

        case EXPR_POSTFIX: {
            Type *t = sema_expr(s, e->lhs);
            e->type = t;
            return e->type;
        }

        case EXPR_BINARY: {
            Type *lt = sema_expr(s, e->lhs);
            Type *rt = sema_expr(s, e->rhs);

            /* Constant folding for pure integer arithmetic/bitwise ops */
            if (e->lhs->kind == EXPR_NUM && e->rhs->kind == EXPR_NUM &&
                !ty_is_ptr_like(lt) && !ty_is_ptr_like(rt)) {
                int32_t a = e->lhs->num, b = e->rhs->num, r = 0;
                bool fold = true;
                switch (e->op) {
                    case TOK_PLUS: r = (int32_t)((uint32_t)a + (uint32_t)b); break;
                    case TOK_MINUS: r = (int32_t)((uint32_t)a - (uint32_t)b); break;
                    case TOK_STAR: r = (int32_t)((uint32_t)a * (uint32_t)b); break;
                    case TOK_SLASH: if (b != 0 && !(a == INT32_MIN && b == -1)) r = a / b; else fold = false; break;
                    case TOK_PERCENT: if (b != 0 && !(a == INT32_MIN && b == -1)) r = a % b; else fold = false; break;
                    case TOK_AMP: r = a & b; break;
                    case TOK_PIPE: r = a | b; break;
                    case TOK_CARET: r = a ^ b; break;
                    case TOK_SHL: r = (int32_t)((uint32_t)a << (b & 31)); break;
                    case TOK_SHR: r = a >> (b & 31); break;
                    case TOK_EQ: r = a == b; break;
                    case TOK_NE: r = a != b; break;
                    case TOK_LT: r = a < b; break;
                    case TOK_LE: r = a <= b; break;
                    case TOK_GT: r = a > b; break;
                    case TOK_GE: r = a >= b; break;
                    default: fold = false; break;
                }
                if (fold) {
                    e->kind = EXPR_NUM;
                    e->num = r;
                    e->type = ty_new(TY_INT, NULL, 0);
                    return e->type;
                }
            }

            if (e->op == TOK_PLUS && ty_is_ptr_like(lt)) {
                e->type = (lt->kind == TY_ARRAY) ? ty_new(TY_PTR, lt->base, 0) : lt;
            } else if (e->op == TOK_PLUS && ty_is_ptr_like(rt)) {
                e->type = (rt->kind == TY_ARRAY) ? ty_new(TY_PTR, rt->base, 0) : rt;
            } else if (e->op == TOK_MINUS && ty_is_ptr_like(lt) && !ty_is_ptr_like(rt)) {
                e->type = (lt->kind == TY_ARRAY) ? ty_new(TY_PTR, lt->base, 0) : lt;
            } else {
                e->type = ty_new(TY_INT, NULL, 0);
            }
            return e->type;
        }

        case EXPR_ASSIGN: {
            Type *lt = sema_expr(s, e->lhs);
            sema_expr(s, e->rhs);
            e->type = lt;
            return e->type;
        }

        case EXPR_TERNARY: {
            sema_expr(s, e->lhs);
            Type *rt = sema_expr(s, e->rhs);
            sema_expr(s, e->third);
            e->type = rt;
            return e->type;
        }

        case EXPR_CALL: {
            if (e->lhs->kind != EXPR_VAR) { s->error = true; return ty_new(TY_INT, NULL, 0); }
            Symbol *fn = lookup_sym(s, e->lhs->name, e->lhs->name_len);
            if (!fn || fn->kind != SYM_FUNC) { s->error = true; return ty_new(TY_INT, NULL, 0); }
            e->sym = fn;
            for (uint32_t i = 0; i < e->nargs; i++) {
                sema_expr(s, e->args[i]);
            }
            e->type = fn->type;
            return e->type;
        }
    }
    return ty_new(TY_INT, NULL, 0);
}

static void sema_stmt(Sema *s, Stmt *st) {
    if (!st || s->error) return;

    switch (st->kind) {
        case STMT_EMPTY:
            break;

        case STMT_BLOCK:
            push_scope(s);
            for (uint32_t i = 0; i < st->nstmts; i++) {
                sema_stmt(s, st->stmts[i]);
            }
            pop_scope(s);
            break;

        case STMT_VARDECL: {
            Symbol *sym = define_sym(s, st->var_name, st->var_name_len, SYM_LOCAL, st->var_type);
            if (st->var_type->kind == TY_ARRAY) {
                sym->addr_taken = true;
            }
            st->var_sym = sym;
            record_fn_local(s, sym);
            if (st->var_init) {
                sema_expr(s, st->var_init);
            }
            break;
        }

        case STMT_EXPR:
            sema_expr(s, st->expr);
            break;

        case STMT_IF:
            sema_expr(s, st->cond);
            sema_stmt(s, st->then_br);
            if (st->else_br) sema_stmt(s, st->else_br);
            break;

        case STMT_WHILE:
            sema_expr(s, st->cond);
            s->loop_depth++;
            sema_stmt(s, st->body);
            s->loop_depth--;
            break;

        case STMT_DOWHILE:
            s->loop_depth++;
            sema_stmt(s, st->body);
            s->loop_depth--;
            sema_expr(s, st->cond);
            break;

        case STMT_FOR:
            push_scope(s);
            if (st->init_stmt) sema_stmt(s, st->init_stmt);
            else if (st->init_expr) sema_expr(s, st->init_expr);
            if (st->cond) sema_expr(s, st->cond);
            if (st->step_expr) sema_expr(s, st->step_expr);
            s->loop_depth++;
            sema_stmt(s, st->body);
            s->loop_depth--;
            pop_scope(s);
            break;

        case STMT_BREAK:
        case STMT_CONTINUE:
            if (s->loop_depth == 0) s->error = true;
            break;

        case STMT_RETURN:
            if (st->expr) sema_expr(s, st->expr);
            break;
    }
}

static uint32_t align_up(uint32_t v, uint32_t a) {
    return (v + (a - 1u)) & ~(a - 1u);
}

bool mc_sema(Program *prog) {
    Sema s;
    memset(&s, 0, sizeof(s));
    push_scope(&s);

    /* 1. Lay out global variables & arrays in Wasm linear memory starting at 0x1000 */
    uint32_t cur_addr = 0x1000u;
    prog->data_base = cur_addr;

    for (uint32_t i = 0; i < prog->nglobals; i++) {
        GlobalDecl *gd = &prog->globals[i];
        cur_addr = align_up(cur_addr, gd->type->align);
        Symbol *sym = define_sym(&s, gd->name, gd->name_len, SYM_GLOBAL, gd->type);
        sym->mem_off = cur_addr;
        sym->addr_taken = true;
        gd->sym = sym;
        cur_addr += gd->type->size;
    }
    cur_addr = align_up(cur_addr, 4u);
    prog->data_size = cur_addr - prog->data_base;

    if (prog->data_size > 0) {
        prog->data_init = (uint8_t *)glorp_calloc(1, prog->data_size);
        for (uint32_t i = 0; i < prog->nglobals; i++) {
            GlobalDecl *gd = &prog->globals[i];
            if (!gd->has_init) continue;
            uint32_t off = gd->sym->mem_off - prog->data_base;
            if (gd->type->kind == TY_ARRAY) {
                uint32_t esz = gd->type->base->size;
                for (uint32_t j = 0; j < gd->arr_init_len; j++) {
                    int32_t v = gd->arr_init[j];
                    if (esz == 1) {
                        prog->data_init[off + j] = (uint8_t)(v & 0xff);
                    } else {
                        uint32_t uv = (uint32_t)v;
                        prog->data_init[off + j * 4 + 0] = (uint8_t)(uv & 0xff);
                        prog->data_init[off + j * 4 + 1] = (uint8_t)((uv >> 8) & 0xff);
                        prog->data_init[off + j * 4 + 2] = (uint8_t)((uv >> 16) & 0xff);
                        prog->data_init[off + j * 4 + 3] = (uint8_t)((uv >> 24) & 0xff);
                    }
                }
            } else if (gd->type->kind == TY_CHAR) {
                prog->data_init[off] = (uint8_t)(gd->init_val & 0xff);
            } else {
                uint32_t uv = (uint32_t)gd->init_val;
                prog->data_init[off + 0] = (uint8_t)(uv & 0xff);
                prog->data_init[off + 1] = (uint8_t)((uv >> 8) & 0xff);
                prog->data_init[off + 2] = (uint8_t)((uv >> 16) & 0xff);
                prog->data_init[off + 3] = (uint8_t)((uv >> 24) & 0xff);
            }
        }
    }

    /* 2. Register all functions (assigning Wasm function indices only to definitions) */
    uint32_t next_fidx = 0;
    for (uint32_t i = 0; i < prog->nfuncs; i++) {
        FuncDecl *fn = &prog->funcs[i];
        Symbol *existing = find_sym_in_scope(s.cur_scope, fn->name, fn->name_len);
        if (!existing) {
            existing = define_sym(&s, fn->name, fn->name_len, SYM_FUNC, fn->ret_type);
            existing->func_idx = UINT32_MAX;
        }
        if (fn->body) {
            if (existing->is_defined) { s.error = true; return false; }
            existing->is_defined = true;
            existing->func_idx = next_fidx++;
            existing->type = fn->ret_type;
        }
        fn->sym = existing;
    }

    /* 3. Type-check and lay out locals / shadow-stack frames for each function definition */
    for (uint32_t i = 0; i < prog->nfuncs; i++) {
        FuncDecl *fn = &prog->funcs[i];
        if (!fn->body) continue;

        s.cur_fn = fn;
        s.n_fn_locals = 0;
        s.loop_depth = 0;
        push_scope(&s);

        for (uint32_t p = 0; p < fn->nparams; p++) {
            Symbol *psym = define_sym(&s, fn->params[p].name, fn->params[p].name_len, SYM_PARAM, fn->params[p].type);
            psym->local_idx = p;
            fn->params[p].sym = psym;
        }

        sema_stmt(&s, fn->body);
        pop_scope(&s);
        if (s.error) return false;

        /* Assign Wasm local indices & shadow-stack frame offsets */
        uint32_t next_local = fn->nparams;
        uint32_t frame_off = 0;

        /* Check if any parameter had its address taken */
        for (uint32_t p = 0; p < fn->nparams; p++) {
            Symbol *psym = fn->params[p].sym;
            if (psym->addr_taken) {
                frame_off = align_up(frame_off, psym->type->align);
                psym->mem_off = frame_off;
                frame_off += psym->type->size;
            }
        }

        for (uint32_t l = 0; l < s.n_fn_locals; l++) {
            Symbol *lsym = s.fn_locals[l];
            if (lsym->addr_taken || lsym->type->kind == TY_ARRAY) {
                lsym->addr_taken = true;
                frame_off = align_up(frame_off, lsym->type->align);
                lsym->mem_off = frame_off;
                frame_off += lsym->type->size;
            } else {
                lsym->local_idx = next_local++;
            }
        }

        fn->frame_size = align_up(frame_off, 16u);
        if (fn->frame_size > 0) {
            fn->fp_local = next_local++;
        }
        fn->ret_tmp_local = next_local++;
        fn->scratch_local = next_local++;
        fn->num_wasm_locals = next_local - fn->nparams;
    }

    return !s.error;
}
