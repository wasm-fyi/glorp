#include "clj_vm.h"
#include "glorp_shim.h"
#include <string.h>

/*
 * Recursive-descent Clojure S-expression parser & bytecode compiler.
 * Supports:
 *   - Integer literals (decimal, negative)
 *   - Symbols & local bindings
 *   - (let [sym expr ...] body...)
 *   - (loop [sym init ...] body...) & (recur arg...)
 *   - (do expr...)
 *   - (if cond then else)
 *   - (+ a b), (- a b), (* a b), (mod a b), (= a b), (< a b)
 *   - (hash-map), (assoc m k v), (dissoc m k), (get m k def), (count m)
 *   - (vector), (conj v x), (vassoc v i x), (nth v i), (vcount v)
 *   - (digest x)
 */

typedef enum {
    TOK_EOF = 0,
    TOK_LPAREN,
    TOK_RPAREN,
    TOK_LBRACK,
    TOK_RBRACK,
    TOK_INT,
    TOK_SYM
} TokKind;

typedef struct {
    const char *p;
    TokKind kind;
    int32_t int_val;
    char sym[40];
} Lexer;

typedef struct {
    char name[40];
    int32_t slot;
} LocalBind;

typedef struct {
    LocalBind locals[32];
    int32_t n_locals;
    int32_t loop_pc;
    int32_t loop_n_binds;
    int32_t loop_base_slot;
    CljBuilder *b;
    Lexer lex;
} Compiler;

static int is_ws(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ',';
}

static int is_delim(char c) {
    return c == '\0' || is_ws(c) || c == '(' || c == ')' || c == '[' || c == ']';
}

static void next_tok(Lexer *L) {
    while (*L->p) {
        if (is_ws(*L->p)) { L->p++; continue; }
        if (*L->p == ';') {
            while (*L->p && *L->p != '\n') L->p++;
            continue;
        }
        break;
    }
    char c = *L->p;
    if (!c) { L->kind = TOK_EOF; return; }
    if (c == '(') { L->p++; L->kind = TOK_LPAREN; return; }
    if (c == ')') { L->p++; L->kind = TOK_RPAREN; return; }
    if (c == '[') { L->p++; L->kind = TOK_LBRACK; return; }
    if (c == ']') { L->p++; L->kind = TOK_RBRACK; return; }

    /* Number or negative number */
    if ((c >= '0' && c <= '9') ||
        (c == '-' && L->p[1] >= '0' && L->p[1] <= '9')) {
        int neg = 0;
        if (c == '-') { neg = 1; L->p++; }
        int64_t v = 0;
        while (*L->p >= '0' && *L->p <= '9') {
            v = v * 10 + (*L->p - '0');
            L->p++;
        }
        L->kind = TOK_INT;
        L->int_val = (int32_t)(neg ? -v : v);
        return;
    }

    size_t i = 0;
    while (!is_delim(*L->p) && i + 1 < sizeof(L->sym)) {
        L->sym[i++] = *L->p++;
    }
    while (!is_delim(*L->p)) L->p++;
    L->sym[i] = '\0';
    L->kind = TOK_SYM;
}

static int sym_eq(const char *a, const char *b) {
    while (*a && *b && *a == *b) { a++; b++; }
    return *a == '\0' && *b == '\0';
}

static void emit(Compiler *C, int32_t op, int32_t a, int32_t b) {
    if (C->b->len < C->b->cap) {
        C->b->code[C->b->len++] = (CljInsn){ op, a, b };
    }
}

static uint32_t emit_patch(Compiler *C, int32_t op) {
    uint32_t idx = C->b->len;
    emit(C, op, 0, 0);
    return idx;
}

static void patch_a(Compiler *C, uint32_t idx, int32_t a) {
    if (idx < C->b->len) C->b->code[idx].a = a;
}

static int32_t find_local(const Compiler *C, const char *name) {
    for (int32_t i = C->n_locals - 1; i >= 0; i--) {
        if (sym_eq(C->locals[i].name, name)) return C->locals[i].slot;
    }
    return -1;
}

static int32_t push_local(Compiler *C, const char *name) {
    int32_t slot = C->n_locals;
    if (slot < 32) {
        size_t i = 0;
        while (name[i] && i + 1 < 40) { C->locals[slot].name[i] = name[i]; i++; }
        C->locals[slot].name[i] = '\0';
        C->locals[slot].slot = slot;
        C->n_locals++;
    }
    return slot;
}

static int compile_expr(Compiler *C);

static int compile_expr_list_last(Compiler *C, TokKind end_tok) {
    int count = 0;
    while (C->lex.kind != end_tok && C->lex.kind != TOK_EOF) {
        if (count > 0) emit(C, OP_POP, 0, 0);
        if (compile_expr(C) != 0) return -1;
        count++;
    }
    if (count == 0) emit(C, OP_CONST_INT, 0, 0);
    return 0;
}

static int compile_expr(Compiler *C) {
    if (C->lex.kind == TOK_INT) {
        emit(C, OP_CONST_INT, C->lex.int_val, 0);
        next_tok(&C->lex);
        return 0;
    }
    if (C->lex.kind == TOK_SYM) {
        int32_t slot = find_local(C, C->lex.sym);
        if (slot < 0) return -1;
        emit(C, OP_LOAD_LOCAL, slot, 0);
        next_tok(&C->lex);
        return 0;
    }
    if (C->lex.kind != TOK_LPAREN) return -1;
    next_tok(&C->lex);
    if (C->lex.kind != TOK_SYM) return -1;

    char head[40];
    for (size_t i = 0; i < 40; i++) {
        head[i] = C->lex.sym[i];
        if (!head[i]) break;
    }
    next_tok(&C->lex);

    if (sym_eq(head, "do")) {
        if (compile_expr_list_last(C, TOK_RPAREN) != 0) return -1;
    } else if (sym_eq(head, "let")) {
        if (C->lex.kind != TOK_LBRACK) return -1;
        next_tok(&C->lex);
        int32_t saved_n = C->n_locals;
        while (C->lex.kind != TOK_RBRACK && C->lex.kind != TOK_EOF) {
            if (C->lex.kind != TOK_SYM) return -1;
            char vname[40];
            for (size_t i = 0; i < 40; i++) { vname[i] = C->lex.sym[i]; if (!vname[i]) break; }
            next_tok(&C->lex);
            if (compile_expr(C) != 0) return -1;
            int32_t slot = push_local(C, vname);
            emit(C, OP_STORE_LOCAL, slot, 0);
        }
        if (C->lex.kind != TOK_RBRACK) return -1;
        next_tok(&C->lex);
        if (compile_expr_list_last(C, TOK_RPAREN) != 0) return -1;
        C->n_locals = saved_n;
    } else if (sym_eq(head, "loop")) {
        if (C->lex.kind != TOK_LBRACK) return -1;
        next_tok(&C->lex);
        int32_t saved_n = C->n_locals;
        int32_t saved_lpc = C->loop_pc;
        int32_t saved_ln = C->loop_n_binds;
        int32_t saved_base = C->loop_base_slot;

        int32_t base_slot = C->n_locals;
        int32_t n_binds = 0;
        while (C->lex.kind != TOK_RBRACK && C->lex.kind != TOK_EOF) {
            if (C->lex.kind != TOK_SYM) return -1;
            char vname[40];
            for (size_t i = 0; i < 40; i++) { vname[i] = C->lex.sym[i]; if (!vname[i]) break; }
            next_tok(&C->lex);
            if (compile_expr(C) != 0) return -1;
            int32_t slot = push_local(C, vname);
            emit(C, OP_STORE_LOCAL, slot, 0);
            n_binds++;
        }
        if (C->lex.kind != TOK_RBRACK) return -1;
        next_tok(&C->lex);

        C->loop_pc = (int32_t)C->b->len;
        C->loop_n_binds = n_binds;
        C->loop_base_slot = base_slot;
        if (compile_expr_list_last(C, TOK_RPAREN) != 0) return -1;

        C->n_locals = saved_n;
        C->loop_pc = saved_lpc;
        C->loop_n_binds = saved_ln;
        C->loop_base_slot = saved_base;
    } else if (sym_eq(head, "recur")) {
        int32_t nargs = 0;
        while (C->lex.kind != TOK_RPAREN && C->lex.kind != TOK_EOF) {
            if (compile_expr(C) != 0) return -1;
            nargs++;
        }
        /* For nested let inside loop, store into loop slots directly if base > 0, else OP_RECUR tail call */
        if (C->loop_base_slot == 0) {
            emit(C, OP_RECUR, C->loop_pc, nargs);
        } else {
            for (int32_t i = nargs - 1; i >= 0; i--) {
                emit(C, OP_STORE_LOCAL, C->loop_base_slot + i, 0);
            }
            emit(C, OP_JMP, C->loop_pc, 0);
        }
    } else if (sym_eq(head, "if")) {
        if (compile_expr(C) != 0) return -1;
        uint32_t jz_idx = emit_patch(C, OP_JZ);
        if (compile_expr(C) != 0) return -1;
        uint32_t jmp_idx = emit_patch(C, OP_JMP);
        patch_a(C, jz_idx, (int32_t)C->b->len);
        if (C->lex.kind != TOK_RPAREN) {
            if (compile_expr(C) != 0) return -1;
        } else {
            emit(C, OP_CONST_INT, 0, 0);
        }
        patch_a(C, jmp_idx, (int32_t)C->b->len);
    } else if (sym_eq(head, "hash-map")) {
        emit(C, OP_HAMT_EMPTY, 0, 0);
        while (C->lex.kind != TOK_RPAREN && C->lex.kind != TOK_EOF) {
            if (compile_expr(C) != 0) return -1;
            if (compile_expr(C) != 0) return -1;
            emit(C, OP_HAMT_ASSOC, 0, 0);
        }
    } else if (sym_eq(head, "vector")) {
        emit(C, OP_PVEC_EMPTY, 0, 0);
        while (C->lex.kind != TOK_RPAREN && C->lex.kind != TOK_EOF) {
            if (compile_expr(C) != 0) return -1;
            emit(C, OP_PVEC_CONJ, 0, 0);
        }
    } else {
        int nargs = 0;
        while (C->lex.kind != TOK_RPAREN && C->lex.kind != TOK_EOF) {
            if (compile_expr(C) != 0) return -1;
            nargs++;
        }
        if (sym_eq(head, "+") && nargs == 2) emit(C, OP_ADD, 0, 0);
        else if (sym_eq(head, "-") && nargs == 2) emit(C, OP_SUB, 0, 0);
        else if (sym_eq(head, "*") && nargs == 2) emit(C, OP_MUL, 0, 0);
        else if (sym_eq(head, "mod") && nargs == 2) emit(C, OP_MOD, 0, 0);
        else if (sym_eq(head, "=") && nargs == 2) emit(C, OP_EQ, 0, 0);
        else if (sym_eq(head, "<") && nargs == 2) emit(C, OP_LT, 0, 0);
        else if (sym_eq(head, "assoc") && nargs == 3) emit(C, OP_HAMT_ASSOC, 0, 0);
        else if (sym_eq(head, "dissoc") && nargs == 2) emit(C, OP_HAMT_DISSOC, 0, 0);
        else if (sym_eq(head, "get") && nargs == 3) emit(C, OP_HAMT_GET, 0, 0);
        else if (sym_eq(head, "count") && nargs == 1) emit(C, OP_HAMT_COUNT, 0, 0);
        else if (sym_eq(head, "conj") && nargs == 2) emit(C, OP_PVEC_CONJ, 0, 0);
        else if (sym_eq(head, "vassoc") && nargs == 3) emit(C, OP_PVEC_ASSOC, 0, 0);
        else if (sym_eq(head, "nth") && nargs == 2) emit(C, OP_PVEC_NTH, 0, 0);
        else if (sym_eq(head, "vcount") && nargs == 1) emit(C, OP_PVEC_COUNT, 0, 0);
        else if (sym_eq(head, "digest") && nargs == 1) emit(C, OP_HASH_TOP, 0, 0);
        else return -1;
    }

    if (C->lex.kind != TOK_RPAREN) return -1;
    next_tok(&C->lex);
    return 0;
}

int clj_compile_sexpr(const char *src, CljBuilder *out) {
    Compiler C;
    memset(&C, 0, sizeof(C));
    C.b = out;
    C.b->len = 0;
    C.loop_pc = -1;
    C.lex.p = src;
    next_tok(&C.lex);
    if (compile_expr(&C) != 0) return -1;
    emit(&C, OP_HALT, 0, 0);
    return 0;
}
