#include "compiler.h"

/* Wasm 1.0 MVP Opcodes */
enum {
    OP_UNREACHABLE = 0x00,
    OP_NOP         = 0x01,
    OP_BLOCK       = 0x02,
    OP_LOOP        = 0x03,
    OP_IF          = 0x04,
    OP_ELSE        = 0x05,
    OP_END         = 0x0b,
    OP_BR          = 0x0c,
    OP_BR_IF       = 0x0d,
    OP_RETURN      = 0x0f,
    OP_CALL        = 0x10,
    OP_DROP        = 0x1a,
    OP_LOCAL_GET   = 0x20,
    OP_LOCAL_SET   = 0x21,
    OP_LOCAL_TEE   = 0x22,
    OP_GLOBAL_GET  = 0x23,
    OP_GLOBAL_SET  = 0x24,
    OP_I32_LOAD    = 0x28,
    OP_I32_LOAD8_S = 0x2c,
    OP_I32_STORE   = 0x36,
    OP_I32_STORE8  = 0x3a,
    OP_I32_CONST   = 0x41,
    OP_I32_EQZ     = 0x45,
    OP_I32_EQ      = 0x46,
    OP_I32_NE      = 0x47,
    OP_I32_LT_S    = 0x48,
    OP_I32_GT_S    = 0x4a,
    OP_I32_LE_S    = 0x4c,
    OP_I32_GE_S    = 0x4e,
    OP_I32_ADD     = 0x6a,
    OP_I32_SUB     = 0x6b,
    OP_I32_MUL     = 0x6c,
    OP_I32_DIV_S   = 0x6d,
    OP_I32_REM_S   = 0x6f,
    OP_I32_AND     = 0x71,
    OP_I32_OR      = 0x72,
    OP_I32_XOR     = 0x73,
    OP_I32_SHL     = 0x74,
    OP_I32_SHR_S   = 0x75
};

#define BLK_VOID 0x40u
#define VAL_I32  0x7fu

typedef struct {
    uint32_t break_depth;
    uint32_t cont_depth;
} LoopFrame;

typedef struct {
    ByteBuf code;
    const FuncDecl *fn;
    uint32_t ctrl_depth;
    LoopFrame loops[32];
    uint32_t nloops;
    bool error;
} FnGen;

static inline void emit_op(FnGen *g, uint8_t op) { bb_push(&g->code, op); }

static inline void emit_i32_const(FnGen *g, int32_t v) {
    emit_op(g, OP_I32_CONST);
    bb_sleb(&g->code, v);
}

static inline void emit_local_get(FnGen *g, uint32_t idx) {
    emit_op(g, OP_LOCAL_GET);
    bb_uleb(&g->code, idx);
}

static inline void emit_local_set(FnGen *g, uint32_t idx) {
    emit_op(g, OP_LOCAL_SET);
    bb_uleb(&g->code, idx);
}

static inline void emit_local_tee(FnGen *g, uint32_t idx) {
    emit_op(g, OP_LOCAL_TEE);
    bb_uleb(&g->code, idx);
}

static inline void emit_load(FnGen *g, const Type *ty) {
    if (ty && ty->kind == TY_CHAR) {
        emit_op(g, OP_I32_LOAD8_S);
        bb_uleb(&g->code, 0); /* align = 1 */
        bb_uleb(&g->code, 0); /* offset = 0 */
    } else {
        emit_op(g, OP_I32_LOAD);
        bb_uleb(&g->code, 2); /* align = 4 */
        bb_uleb(&g->code, 0); /* offset = 0 */
    }
}

static inline void emit_store(FnGen *g, const Type *ty) {
    if (ty && ty->kind == TY_CHAR) {
        emit_op(g, OP_I32_STORE8);
        bb_uleb(&g->code, 0);
        bb_uleb(&g->code, 0);
    } else {
        emit_op(g, OP_I32_STORE);
        bb_uleb(&g->code, 2);
        bb_uleb(&g->code, 0);
    }
}

static void emit_epilogue_sp(FnGen *g) {
    if (g->fn->frame_size > 0) {
        emit_op(g, OP_GLOBAL_GET);
        bb_uleb(&g->code, 0);
        emit_i32_const(g, (int32_t)g->fn->frame_size);
        emit_op(g, OP_I32_ADD);
        emit_op(g, OP_GLOBAL_SET);
        bb_uleb(&g->code, 0);
    }
}

static void emit_expr(FnGen *g, const Expr *e);

static bool is_local_scalar_var(const Expr *e) {
    return e->kind == EXPR_VAR && e->sym &&
           (e->sym->kind == SYM_LOCAL || e->sym->kind == SYM_PARAM) &&
           !e->sym->addr_taken && e->sym->type->kind != TY_ARRAY;
}

static void emit_addr(FnGen *g, const Expr *e) {
    switch (e->kind) {
        case EXPR_VAR: {
            const Symbol *sym = e->sym;
            if (sym->kind == SYM_GLOBAL) {
                emit_i32_const(g, (int32_t)sym->mem_off);
            } else {
                emit_local_get(g, g->fn->fp_local);
                if (sym->mem_off > 0) {
                    emit_i32_const(g, (int32_t)sym->mem_off);
                    emit_op(g, OP_I32_ADD);
                }
            }
            return;
        }
        case EXPR_DEREF:
            emit_expr(g, e->lhs);
            return;
        case EXPR_INDEX: {
            emit_expr(g, e->lhs);
            emit_expr(g, e->rhs);
            uint32_t esz = ty_elem_size(e->lhs->type);
            if (esz > 1) {
                emit_i32_const(g, (int32_t)esz);
                emit_op(g, OP_I32_MUL);
            }
            emit_op(g, OP_I32_ADD);
            return;
        }
        default:
            g->error = true;
            return;
    }
}

static void emit_bin_op(FnGen *g, TokenKind op) {
    switch (op) {
        case TOK_PLUS:    case TOK_PLUS_EQ:    emit_op(g, OP_I32_ADD); break;
        case TOK_MINUS:   case TOK_MINUS_EQ:   emit_op(g, OP_I32_SUB); break;
        case TOK_STAR:    case TOK_STAR_EQ:    emit_op(g, OP_I32_MUL); break;
        case TOK_SLASH:   case TOK_SLASH_EQ:   emit_op(g, OP_I32_DIV_S); break;
        case TOK_PERCENT: case TOK_PERCENT_EQ: emit_op(g, OP_I32_REM_S); break;
        case TOK_AMP:     case TOK_AMP_EQ:     emit_op(g, OP_I32_AND); break;
        case TOK_PIPE:    case TOK_PIPE_EQ:    emit_op(g, OP_I32_OR); break;
        case TOK_CARET:   case TOK_CARET_EQ:   emit_op(g, OP_I32_XOR); break;
        case TOK_SHL:     case TOK_SHL_EQ:     emit_op(g, OP_I32_SHL); break;
        case TOK_SHR:     case TOK_SHR_EQ:     emit_op(g, OP_I32_SHR_S); break;
        case TOK_EQ:      emit_op(g, OP_I32_EQ); break;
        case TOK_NE:      emit_op(g, OP_I32_NE); break;
        case TOK_LT:      emit_op(g, OP_I32_LT_S); break;
        case TOK_LE:      emit_op(g, OP_I32_LE_S); break;
        case TOK_GT:      emit_op(g, OP_I32_GT_S); break;
        case TOK_GE:      emit_op(g, OP_I32_GE_S); break;
        default:          g->error = true; break;
    }
}

static void emit_expr(FnGen *g, const Expr *e) {
    if (!e || g->error) return;

    switch (e->kind) {
        case EXPR_NUM:
            emit_i32_const(g, e->num);
            return;

        case EXPR_VAR: {
            const Symbol *sym = e->sym;
            if (sym->type->kind == TY_ARRAY) {
                /* Array decays to base address */
                emit_addr(g, e);
            } else if (is_local_scalar_var(e)) {
                emit_local_get(g, sym->local_idx);
            } else {
                emit_addr(g, e);
                emit_load(g, sym->type);
            }
            return;
        }

        case EXPR_ADDR:
            emit_addr(g, e->lhs);
            return;

        case EXPR_DEREF:
            emit_expr(g, e->lhs);
            if (e->type->kind != TY_ARRAY) {
                emit_load(g, e->type);
            }
            return;

        case EXPR_INDEX:
            emit_addr(g, e);
            if (e->type->kind != TY_ARRAY) {
                emit_load(g, e->type);
            }
            return;

        case EXPR_UNARY: {
            if (e->op == TOK_PLUS) {
                emit_expr(g, e->lhs);
            } else if (e->op == TOK_MINUS) {
                emit_i32_const(g, 0);
                emit_expr(g, e->lhs);
                emit_op(g, OP_I32_SUB);
            } else if (e->op == TOK_BANG) {
                emit_expr(g, e->lhs);
                emit_op(g, OP_I32_EQZ);
            } else if (e->op == TOK_TILDE) {
                emit_expr(g, e->lhs);
                emit_i32_const(g, -1);
                emit_op(g, OP_I32_XOR);
            } else if (e->op == TOK_INC || e->op == TOK_DEC) {
                int32_t step = ty_is_ptr_like(e->lhs->type) ? (int32_t)ty_elem_size(e->lhs->type) : 1;
                if (e->op == TOK_DEC) step = -step;
                if (is_local_scalar_var(e->lhs)) {
                    emit_local_get(g, e->lhs->sym->local_idx);
                    emit_i32_const(g, step);
                    emit_op(g, OP_I32_ADD);
                    emit_local_tee(g, e->lhs->sym->local_idx);
                } else {
                    emit_addr(g, e->lhs);
                    emit_local_tee(g, g->fn->scratch_local);
                    emit_local_get(g, g->fn->scratch_local);
                    emit_load(g, e->lhs->type);
                    emit_i32_const(g, step);
                    emit_op(g, OP_I32_ADD);
                    emit_local_tee(g, g->fn->scratch_local);
                    emit_store(g, e->lhs->type);
                    emit_local_get(g, g->fn->scratch_local);
                }
            }
            return;
        }

        case EXPR_POSTFIX: {
            int32_t step = ty_is_ptr_like(e->lhs->type) ? (int32_t)ty_elem_size(e->lhs->type) : 1;
            if (e->op == TOK_DEC) step = -step;
            if (is_local_scalar_var(e->lhs)) {
                emit_local_get(g, e->lhs->sym->local_idx);
                emit_local_tee(g, g->fn->scratch_local);
                emit_i32_const(g, step);
                emit_op(g, OP_I32_ADD);
                emit_local_set(g, e->lhs->sym->local_idx);
                emit_local_get(g, g->fn->scratch_local);
            } else {
                emit_addr(g, e->lhs);
                emit_local_tee(g, g->fn->scratch_local);
                emit_local_get(g, g->fn->scratch_local);
                emit_load(g, e->lhs->type);
                emit_local_tee(g, g->fn->scratch_local);
                emit_i32_const(g, step);
                emit_op(g, OP_I32_ADD);
                emit_store(g, e->lhs->type);
                emit_local_get(g, g->fn->scratch_local);
            }
            return;
        }

        case EXPR_BINARY: {
            /* Short-circuit logical && and || */
            if (e->op == TOK_ANDAND) {
                emit_expr(g, e->lhs);
                emit_op(g, OP_IF); bb_push(&g->code, VAL_I32);
                g->ctrl_depth++;
                emit_expr(g, e->rhs);
                emit_op(g, OP_I32_EQZ);
                emit_op(g, OP_I32_EQZ);
                emit_op(g, OP_ELSE);
                emit_i32_const(g, 0);
                emit_op(g, OP_END);
                g->ctrl_depth--;
                return;
            }
            if (e->op == TOK_OROR) {
                emit_expr(g, e->lhs);
                emit_op(g, OP_IF); bb_push(&g->code, VAL_I32);
                g->ctrl_depth++;
                emit_i32_const(g, 1);
                emit_op(g, OP_ELSE);
                emit_expr(g, e->rhs);
                emit_op(g, OP_I32_EQZ);
                emit_op(g, OP_I32_EQZ);
                emit_op(g, OP_END);
                g->ctrl_depth--;
                return;
            }

            /* Pointer arithmetic scaling */
            bool lp = ty_is_ptr_like(e->lhs->type);
            bool rp = ty_is_ptr_like(e->rhs->type);
            if (e->op == TOK_PLUS && lp && !rp) {
                emit_expr(g, e->lhs);
                emit_expr(g, e->rhs);
                uint32_t sz = ty_elem_size(e->lhs->type);
                if (sz > 1) { emit_i32_const(g, (int32_t)sz); emit_op(g, OP_I32_MUL); }
                emit_op(g, OP_I32_ADD);
                return;
            }
            if (e->op == TOK_PLUS && !lp && rp) {
                emit_expr(g, e->lhs);
                uint32_t sz = ty_elem_size(e->rhs->type);
                if (sz > 1) { emit_i32_const(g, (int32_t)sz); emit_op(g, OP_I32_MUL); }
                emit_expr(g, e->rhs);
                emit_op(g, OP_I32_ADD);
                return;
            }
            if (e->op == TOK_MINUS && lp && !rp) {
                emit_expr(g, e->lhs);
                emit_expr(g, e->rhs);
                uint32_t sz = ty_elem_size(e->lhs->type);
                if (sz > 1) { emit_i32_const(g, (int32_t)sz); emit_op(g, OP_I32_MUL); }
                emit_op(g, OP_I32_SUB);
                return;
            }
            if (e->op == TOK_MINUS && lp && rp) {
                emit_expr(g, e->lhs);
                emit_expr(g, e->rhs);
                emit_op(g, OP_I32_SUB);
                uint32_t sz = ty_elem_size(e->lhs->type);
                if (sz > 1) { emit_i32_const(g, (int32_t)sz); emit_op(g, OP_I32_DIV_S); }
                return;
            }

            emit_expr(g, e->lhs);
            emit_expr(g, e->rhs);
            emit_bin_op(g, e->op);
            return;
        }

        case EXPR_TERNARY:
            emit_expr(g, e->lhs);
            emit_op(g, OP_IF); bb_push(&g->code, VAL_I32);
            g->ctrl_depth++;
            emit_expr(g, e->rhs);
            emit_op(g, OP_ELSE);
            emit_expr(g, e->third);
            emit_op(g, OP_END);
            g->ctrl_depth--;
            return;

        case EXPR_ASSIGN: {
            bool ptr_scale = ty_is_ptr_like(e->lhs->type) &&
                             (e->op == TOK_PLUS_EQ || e->op == TOK_MINUS_EQ);
            uint32_t scale = ptr_scale ? ty_elem_size(e->lhs->type) : 1;

            if (is_local_scalar_var(e->lhs)) {
                uint32_t lidx = e->lhs->sym->local_idx;
                if (e->op == TOK_ASSIGN) {
                    emit_expr(g, e->rhs);
                    emit_local_tee(g, lidx);
                } else {
                    emit_local_get(g, lidx);
                    emit_expr(g, e->rhs);
                    if (scale > 1) { emit_i32_const(g, (int32_t)scale); emit_op(g, OP_I32_MUL); }
                    emit_bin_op(g, e->op);
                    emit_local_tee(g, lidx);
                }
            } else {
                if (e->op == TOK_ASSIGN) {
                    emit_addr(g, e->lhs);
                    emit_expr(g, e->rhs);
                    emit_local_tee(g, g->fn->scratch_local);
                    emit_store(g, e->lhs->type);
                    emit_local_get(g, g->fn->scratch_local);
                } else {
                    emit_addr(g, e->lhs);
                    emit_local_tee(g, g->fn->scratch_local);
                    emit_local_get(g, g->fn->scratch_local);
                    emit_load(g, e->lhs->type);
                    emit_expr(g, e->rhs);
                    if (scale > 1) { emit_i32_const(g, (int32_t)scale); emit_op(g, OP_I32_MUL); }
                    emit_bin_op(g, e->op);
                    emit_local_tee(g, g->fn->scratch_local);
                    emit_store(g, e->lhs->type);
                    emit_local_get(g, g->fn->scratch_local);
                }
            }
            return;
        }

        case EXPR_CALL:
            for (uint32_t i = 0; i < e->nargs; i++) {
                emit_expr(g, e->args[i]);
            }
            emit_op(g, OP_CALL);
            bb_uleb(&g->code, e->sym->func_idx);
            return;

        case EXPR_SIZEOF:
            emit_i32_const(g, 4);
            return;
    }
}

static void emit_stmt(FnGen *g, const Stmt *st) {
    if (!st || g->error) return;

    switch (st->kind) {
        case STMT_EMPTY:
            return;

        case STMT_BLOCK:
            for (uint32_t i = 0; i < st->nstmts; i++) {
                emit_stmt(g, st->stmts[i]);
            }
            return;

        case STMT_VARDECL: {
            if (!st->var_init) return;
            Symbol *sym = st->var_sym;
            if (!sym->addr_taken && sym->type->kind != TY_ARRAY) {
                emit_expr(g, st->var_init);
                emit_local_set(g, sym->local_idx);
            } else {
                emit_local_get(g, g->fn->fp_local);
                if (sym->mem_off > 0) {
                    emit_i32_const(g, (int32_t)sym->mem_off);
                    emit_op(g, OP_I32_ADD);
                }
                emit_expr(g, st->var_init);
                emit_store(g, sym->type);
            }
            return;
        }

        case STMT_EXPR:
            emit_expr(g, st->expr);
            if (!st->expr->type || st->expr->type->kind != TY_VOID) {
                emit_op(g, OP_DROP);
            }
            return;

        case STMT_IF:
            emit_expr(g, st->cond);
            emit_op(g, OP_IF); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            emit_stmt(g, st->then_br);
            if (st->else_br) {
                emit_op(g, OP_ELSE);
                emit_stmt(g, st->else_br);
            }
            emit_op(g, OP_END);
            g->ctrl_depth--;
            return;

        case STMT_WHILE: {
            /* block $break { loop $cont { if (!cond) br $break; body; br $cont } } */
            emit_op(g, OP_BLOCK); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            uint32_t brk_d = g->ctrl_depth;

            emit_op(g, OP_LOOP); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            uint32_t cnt_d = g->ctrl_depth;

            emit_expr(g, st->cond);
            emit_op(g, OP_I32_EQZ);
            emit_op(g, OP_BR_IF); bb_uleb(&g->code, g->ctrl_depth - brk_d);

            g->loops[g->nloops].break_depth = brk_d;
            g->loops[g->nloops].cont_depth = cnt_d;
            g->nloops++;
            emit_stmt(g, st->body);
            g->nloops--;

            emit_op(g, OP_BR); bb_uleb(&g->code, g->ctrl_depth - cnt_d);
            emit_op(g, OP_END); g->ctrl_depth--;
            emit_op(g, OP_END); g->ctrl_depth--;
            return;
        }

        case STMT_DOWHILE: {
            /* block $break { loop $top { block $cont { body }; if (cond) br $top } } */
            emit_op(g, OP_BLOCK); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            uint32_t brk_d = g->ctrl_depth;

            emit_op(g, OP_LOOP); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            uint32_t top_d = g->ctrl_depth;

            emit_op(g, OP_BLOCK); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            uint32_t cnt_d = g->ctrl_depth;

            g->loops[g->nloops].break_depth = brk_d;
            g->loops[g->nloops].cont_depth = cnt_d;
            g->nloops++;
            emit_stmt(g, st->body);
            g->nloops--;

            emit_op(g, OP_END); g->ctrl_depth--;
            emit_expr(g, st->cond);
            emit_op(g, OP_BR_IF); bb_uleb(&g->code, g->ctrl_depth - top_d);
            emit_op(g, OP_END); g->ctrl_depth--;
            emit_op(g, OP_END); g->ctrl_depth--;
            return;
        }

        case STMT_FOR: {
            if (st->init_stmt) {
                emit_stmt(g, st->init_stmt);
            } else if (st->init_expr) {
                emit_expr(g, st->init_expr);
                if (!st->init_expr->type || st->init_expr->type->kind != TY_VOID) {
                    emit_op(g, OP_DROP);
                }
            }
            /* block $break { loop $top { if (!cond) br $break; block $cont { body }; step; br $top } } */
            emit_op(g, OP_BLOCK); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            uint32_t brk_d = g->ctrl_depth;

            emit_op(g, OP_LOOP); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            uint32_t top_d = g->ctrl_depth;

            if (st->cond) {
                emit_expr(g, st->cond);
                emit_op(g, OP_I32_EQZ);
                emit_op(g, OP_BR_IF); bb_uleb(&g->code, g->ctrl_depth - brk_d);
            }

            emit_op(g, OP_BLOCK); bb_push(&g->code, BLK_VOID);
            g->ctrl_depth++;
            uint32_t cnt_d = g->ctrl_depth;

            g->loops[g->nloops].break_depth = brk_d;
            g->loops[g->nloops].cont_depth = cnt_d;
            g->nloops++;
            emit_stmt(g, st->body);
            g->nloops--;

            emit_op(g, OP_END); g->ctrl_depth--; /* end $cont */

            if (st->step_expr) {
                emit_expr(g, st->step_expr);
                if (!st->step_expr->type || st->step_expr->type->kind != TY_VOID) {
                    emit_op(g, OP_DROP);
                }
            }

            emit_op(g, OP_BR); bb_uleb(&g->code, g->ctrl_depth - top_d);
            emit_op(g, OP_END); g->ctrl_depth--; /* end $top */
            emit_op(g, OP_END); g->ctrl_depth--; /* end $break */
            return;
        }

        case STMT_BREAK: {
            uint32_t target = g->loops[g->nloops - 1].break_depth;
            emit_op(g, OP_BR);
            bb_uleb(&g->code, g->ctrl_depth - target);
            return;
        }

        case STMT_CONTINUE: {
            uint32_t target = g->loops[g->nloops - 1].cont_depth;
            emit_op(g, OP_BR);
            bb_uleb(&g->code, g->ctrl_depth - target);
            return;
        }

        case STMT_RETURN: {
            bool is_void = (g->fn->ret_type->kind == TY_VOID);
            if (!is_void) {
                if (st->expr) emit_expr(g, st->expr);
                else emit_i32_const(g, 0);
                if (g->fn->frame_size > 0) {
                    emit_local_set(g, g->fn->ret_tmp_local);
                    emit_epilogue_sp(g);
                    emit_local_get(g, g->fn->ret_tmp_local);
                }
            } else {
                emit_epilogue_sp(g);
            }
            emit_op(g, OP_RETURN);
            return;
        }
    }
}

static void emit_section(ByteBuf *mod, uint8_t sec_id, const ByteBuf *payload) {
    bb_push(mod, sec_id);
    bb_uleb(mod, (uint32_t)payload->len);
    bb_append(mod, payload->data, payload->len);
}

typedef struct {
    uint32_t nparams;
    bool has_ret;
} FuncSig;

bool mc_codegen_wasm(const Program *prog, ByteBuf *out_wasm) {
    /* Collect defined functions in order */
    const FuncDecl *defs[64];
    uint32_t ndefs = 0;
    for (uint32_t i = 0; i < prog->nfuncs; i++) {
        if (prog->funcs[i].body && ndefs < 64) {
            defs[ndefs++] = &prog->funcs[i];
        }
    }
    if (ndefs == 0) return false;

    /* Deduplicate function type signatures */
    FuncSig sigs[64];
    uint32_t nsigs = 0;
    uint32_t fn_type_idx[64];

    for (uint32_t i = 0; i < ndefs; i++) {
        uint32_t np = defs[i]->nparams;
        bool hr = (defs[i]->ret_type->kind != TY_VOID);
        uint32_t found = UINT32_MAX;
        for (uint32_t s = 0; s < nsigs; s++) {
            if (sigs[s].nparams == np && sigs[s].has_ret == hr) {
                found = s;
                break;
            }
        }
        if (found == UINT32_MAX) {
            found = nsigs;
            sigs[nsigs].nparams = np;
            sigs[nsigs].has_ret = hr;
            nsigs++;
        }
        fn_type_idx[i] = found;
    }

    bb_init(out_wasm, 4096);
    /* Magic & Version 1 */
    static const uint8_t hdr[8] = { 0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00 };
    bb_append(out_wasm, hdr, 8);

    /* Section 1: Type */
    ByteBuf sec;
    bb_init(&sec, 256);
    bb_uleb(&sec, nsigs);
    for (uint32_t s = 0; s < nsigs; s++) {
        bb_push(&sec, 0x60); /* func type */
        bb_uleb(&sec, sigs[s].nparams);
        for (uint32_t p = 0; p < sigs[s].nparams; p++) bb_push(&sec, VAL_I32);
        bb_uleb(&sec, sigs[s].has_ret ? 1u : 0u);
        if (sigs[s].has_ret) bb_push(&sec, VAL_I32);
    }
    emit_section(out_wasm, 1, &sec);

    /* Section 3: Function */
    sec.len = 0;
    bb_uleb(&sec, ndefs);
    for (uint32_t i = 0; i < ndefs; i++) bb_uleb(&sec, fn_type_idx[i]);
    emit_section(out_wasm, 3, &sec);

    /* Section 5: Memory (1 page = 64 KiB) */
    sec.len = 0;
    bb_uleb(&sec, 1);
    bb_push(&sec, 0x00); /* limits: min only */
    bb_uleb(&sec, 1);
    emit_section(out_wasm, 5, &sec);

    /* Section 6: Global ($sp = mut i32 = 61440 = 0xF000) */
    sec.len = 0;
    bb_uleb(&sec, 1);
    bb_push(&sec, VAL_I32);
    bb_push(&sec, 0x01); /* mutable */
    bb_push(&sec, OP_I32_CONST);
    bb_sleb(&sec, 0xF000);
    bb_push(&sec, OP_END);
    emit_section(out_wasm, 6, &sec);

    /* Section 7: Export (memory + every defined function) */
    sec.len = 0;
    bb_uleb(&sec, ndefs + 1);
    /* memory export */
    bb_uleb(&sec, 6);
    bb_append(&sec, "memory", 6);
    bb_push(&sec, 0x02); /* memory kind */
    bb_uleb(&sec, 0);
    for (uint32_t i = 0; i < ndefs; i++) {
        bb_uleb(&sec, defs[i]->name_len);
        bb_append(&sec, defs[i]->name, defs[i]->name_len);
        bb_push(&sec, 0x00); /* func kind */
        bb_uleb(&sec, i);
    }
    emit_section(out_wasm, 7, &sec);

    /* Section 10: Code */
    sec.len = 0;
    bb_uleb(&sec, ndefs);
    for (uint32_t i = 0; i < ndefs; i++) {
        const FuncDecl *fn = defs[i];
        FnGen g;
        memset(&g, 0, sizeof(g));
        bb_init(&g.code, 512);
        g.fn = fn;

        /* Local declarations: single compressed run of num_wasm_locals i32s */
        if (fn->num_wasm_locals > 0) {
            bb_uleb(&g.code, 1);
            bb_uleb(&g.code, fn->num_wasm_locals);
            bb_push(&g.code, VAL_I32);
        } else {
            bb_uleb(&g.code, 0);
        }

        /* Shadow stack prologue */
        if (fn->frame_size > 0) {
            emit_op(&g, OP_GLOBAL_GET); bb_uleb(&g.code, 0);
            emit_i32_const(&g, (int32_t)fn->frame_size);
            emit_op(&g, OP_I32_SUB);
            emit_local_tee(&g, fn->fp_local);
            emit_op(&g, OP_GLOBAL_SET); bb_uleb(&g.code, 0);

            /* Spill any address-taken parameters into their shadow-stack slots */
            for (uint32_t p = 0; p < fn->nparams; p++) {
                const Symbol *psym = fn->params[p].sym;
                if (psym->addr_taken) {
                    emit_local_get(&g, fn->fp_local);
                    if (psym->mem_off > 0) {
                        emit_i32_const(&g, (int32_t)psym->mem_off);
                        emit_op(&g, OP_I32_ADD);
                    }
                    emit_local_get(&g, p);
                    emit_store(&g, psym->type);
                }
            }
        }

        emit_stmt(&g, fn->body);
        if (g.error) return false;

        /* Implicit fallthrough epilogue */
        emit_epilogue_sp(&g);
        if (fn->ret_type->kind != TY_VOID) {
            emit_i32_const(&g, 0);
        }
        emit_op(&g, OP_END);

        bb_uleb(&sec, (uint32_t)g.code.len);
        bb_append(&sec, g.code.data, g.code.len);
    }
    emit_section(out_wasm, 10, &sec);

    /* Section 11: Data (if globals exist) */
    if (prog->data_size > 0) {
        sec.len = 0;
        bb_uleb(&sec, 1); /* 1 active segment */
        bb_uleb(&sec, 0); /* memory index 0 */
        bb_push(&sec, OP_I32_CONST);
        bb_sleb(&sec, (int32_t)prog->data_base);
        bb_push(&sec, OP_END);
        bb_uleb(&sec, prog->data_size);
        bb_append(&sec, prog->data_init, prog->data_size);
        emit_section(out_wasm, 11, &sec);
    }

    return true;
}
