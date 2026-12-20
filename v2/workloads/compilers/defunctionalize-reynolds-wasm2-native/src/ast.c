#include "ast.h"

static int32_t g_next_ho_id = 1;

static HoExpr *alloc_ho(HoKind k) {
    HoExpr *e = (HoExpr *)glorp_calloc(1, sizeof(HoExpr));
    e->kind = k;
    e->id = g_next_ho_id++;
    return e;
}

HoExpr *mk_int(int64_t v) {
    HoExpr *e = alloc_ho(HO_INT);
    e->ival = v;
    return e;
}

HoExpr *mk_bool(bool b) {
    HoExpr *e = alloc_ho(HO_BOOL);
    e->ival = b ? 1 : 0;
    return e;
}

HoExpr *mk_var(int32_t sym) {
    HoExpr *e = alloc_ho(HO_VAR);
    e->sym = sym;
    return e;
}

HoExpr *mk_lam(int32_t param, int32_t sig_hint, HoExpr *body) {
    HoExpr *e = alloc_ho(HO_LAM);
    e->sym = param;
    e->sig_hint = sig_hint;
    e->a = body;
    return e;
}

HoExpr *mk_app(int32_t sig_hint, HoExpr *fn, HoExpr *arg) {
    HoExpr *e = alloc_ho(HO_APP);
    e->sig_hint = sig_hint;
    e->a = fn;
    e->b = arg;
    return e;
}

HoExpr *mk_let(int32_t sym, HoExpr *val, HoExpr *body) {
    HoExpr *e = alloc_ho(HO_LET);
    e->sym = sym;
    e->a = val;
    e->b = body;
    return e;
}

HoExpr *mk_letrec(int32_t sym, HoExpr *val, HoExpr *body) {
    HoExpr *e = alloc_ho(HO_LETREC);
    e->sym = sym;
    e->a = val;
    e->b = body;
    return e;
}

HoExpr *mk_if(HoExpr *cond, HoExpr *t, HoExpr *e_branch) {
    HoExpr *e = alloc_ho(HO_IF);
    e->a = cond;
    e->b = t;
    e->c = e_branch;
    return e;
}

HoExpr *mk_binop(BinOp op, HoExpr *l, HoExpr *r) {
    HoExpr *e = alloc_ho(HO_BINOP);
    e->bop = op;
    e->a = l;
    e->b = r;
    return e;
}

HoExpr *mk_pair(HoExpr *l, HoExpr *r) {
    HoExpr *e = alloc_ho(HO_PAIR);
    e->a = l;
    e->b = r;
    return e;
}

HoExpr *mk_fst(HoExpr *p) {
    HoExpr *e = alloc_ho(HO_FST);
    e->a = p;
    return e;
}

HoExpr *mk_snd(HoExpr *p) {
    HoExpr *e = alloc_ho(HO_SND);
    e->a = p;
    return e;
}

enum {
    S_F = 1, S_G, S_H, S_K, S_X, S_Y, S_Z, S_N, S_M, S_R, S_ACC,
    S_INC, S_ADD, S_MUL, S_COMPOSE, S_TWICE, S_FACT, S_FIB,
    S_CONT, S_RES, S_P, S_A, S_B, S_C, S_V, S_ITER, S_FOLD, S_S, S_KCOMB
};

/* Signature classes for specialized first-order `apply` switch dispatchers */
enum {
    SIG_INT_TO_INT = 0,     /* int -> int (continuations, numeric closures) */
    SIG_FN_TO_FN   = 1,     /* (int -> int) -> (int -> int) (higher-order combinators) */
    SIG_PAIR_TO_INT = 2,    /* (int, cont) -> int (CPS recursive calls) */
    SIG_CURRY_2    = 3      /* int -> (int -> int) */
};

static HoExpr *mk_app2(int32_t sig1, int32_t sig2, HoExpr *f, HoExpr *x, HoExpr *y) {
    return mk_app(sig2, mk_app(sig1, f, x), y);
}

/* 1. CPS Factorial with nested continuation closures capturing (n, k) */
static HoExpr *prog_cps_fact(int64_t n_val, int64_t bias) {
    HoExpr *cont = mk_lam(S_R, SIG_INT_TO_INT,
        mk_app(SIG_INT_TO_INT, mk_var(S_K),
            mk_binop(BIN_MUL, mk_var(S_N), mk_var(S_R))));
    HoExpr *rec_call = mk_app(SIG_PAIR_TO_INT, mk_var(S_FACT),
        mk_pair(mk_binop(BIN_SUB, mk_var(S_N), mk_int(1)), cont));
    HoExpr *base_call = mk_app(SIG_INT_TO_INT, mk_var(S_K), mk_int(1));
    HoExpr *body = mk_let(S_N, mk_fst(mk_var(S_P)),
        mk_let(S_K, mk_snd(mk_var(S_P)),
            mk_if(mk_binop(BIN_EQ, mk_var(S_N), mk_int(0)), base_call, rec_call)));
    HoExpr *lam_fact = mk_lam(S_P, SIG_PAIR_TO_INT, body);
    HoExpr *top_cont = mk_lam(S_X, SIG_INT_TO_INT,
        mk_binop(BIN_ADD, mk_var(S_X), mk_int(bias)));
    return mk_letrec(S_FACT, lam_fact,
        mk_app(SIG_PAIR_TO_INT, mk_var(S_FACT), mk_pair(mk_int(n_val), top_cont)));
}

/* 2. CPS Fibonacci branching into two distinct continuation constructors */
static HoExpr *prog_cps_fib(int64_t n_val) {
    HoExpr *k_inner = mk_lam(S_B, SIG_INT_TO_INT,
        mk_app(SIG_INT_TO_INT, mk_var(S_K), mk_binop(BIN_ADD, mk_var(S_A), mk_var(S_B))));
    HoExpr *k_outer = mk_lam(S_A, SIG_INT_TO_INT,
        mk_app(SIG_PAIR_TO_INT, mk_var(S_FIB),
            mk_pair(mk_binop(BIN_SUB, mk_var(S_N), mk_int(2)), k_inner)));
    HoExpr *rec = mk_app(SIG_PAIR_TO_INT, mk_var(S_FIB),
        mk_pair(mk_binop(BIN_SUB, mk_var(S_N), mk_int(1)), k_outer));
    HoExpr *body = mk_let(S_N, mk_fst(mk_var(S_P)),
        mk_let(S_K, mk_snd(mk_var(S_P)),
            mk_if(mk_binop(BIN_LT, mk_var(S_N), mk_int(2)),
                mk_app(SIG_INT_TO_INT, mk_var(S_K), mk_var(S_N)),
                rec)));
    HoExpr *lam_fib = mk_lam(S_P, SIG_PAIR_TO_INT, body);
    HoExpr *top_k = mk_lam(S_X, SIG_INT_TO_INT,
        mk_binop(BIN_ADD, mk_binop(BIN_MUL, mk_var(S_X), mk_int(3)), mk_int(1)));
    return mk_letrec(S_FIB, lam_fib,
        mk_app(SIG_PAIR_TO_INT, mk_var(S_FIB), mk_pair(mk_int(n_val), top_k)));
}

/* 3. Higher-order Church numerals */
static HoExpr *mk_church(int n) {
    HoExpr *body = mk_var(S_X);
    for (int i = 0; i < n; i++) {
        body = mk_app(SIG_INT_TO_INT, mk_var(S_F), body);
    }
    return mk_lam(S_F, SIG_FN_TO_FN, mk_lam(S_X, SIG_INT_TO_INT, body));
}

static HoExpr *prog_church_arith(int n1, int n2, int n3) {
    HoExpr *compose = mk_lam(S_F, SIG_FN_TO_FN,
        mk_lam(S_G, SIG_FN_TO_FN,
            mk_lam(S_X, SIG_FN_TO_FN,
                mk_app(SIG_FN_TO_FN, mk_var(S_F),
                    mk_app(SIG_FN_TO_FN, mk_var(S_G), mk_var(S_X))))));
    HoExpr *twice = mk_lam(S_F, SIG_FN_TO_FN,
        mk_lam(S_X, SIG_INT_TO_INT,
            mk_app(SIG_INT_TO_INT, mk_var(S_F),
                mk_app(SIG_INT_TO_INT, mk_var(S_F), mk_var(S_X)))));
    HoExpr *inc = mk_lam(S_X, SIG_INT_TO_INT, mk_binop(BIN_ADD, mk_var(S_X), mk_int(1)));
    HoExpr *cA = mk_church(n1);
    HoExpr *cB = mk_church(n2);
    HoExpr *cC = mk_church(n3);

    HoExpr *comp_bc = mk_app2(SIG_FN_TO_FN, SIG_FN_TO_FN, mk_var(S_COMPOSE), mk_var(S_B), mk_var(S_C));
    HoExpr *comp_abc = mk_app2(SIG_FN_TO_FN, SIG_FN_TO_FN, mk_var(S_COMPOSE), mk_var(S_A), comp_bc);
    HoExpr *fn1 = mk_app(SIG_FN_TO_FN, comp_abc, mk_var(S_INC));
    HoExpr *fn2 = mk_app(SIG_FN_TO_FN, mk_var(S_TWICE), fn1);
    HoExpr *res = mk_app(SIG_INT_TO_INT, fn2, mk_int(5));

    return mk_let(S_COMPOSE, compose,
        mk_let(S_TWICE, twice,
            mk_let(S_INC, inc,
                mk_let(S_A, cA,
                    mk_let(S_B, cB,
                        mk_let(S_C, cC, res))))));
}

/* 4. Curried higher-order fold over integer range [1..N] with closure combiner */
static HoExpr *prog_ho_fold(int64_t n_val, int64_t mul_k) {
    HoExpr *add_k = mk_lam(S_A, SIG_CURRY_2,
        mk_lam(S_B, SIG_INT_TO_INT,
            mk_binop(BIN_ADD, mk_binop(BIN_MUL, mk_var(S_A), mk_int(mul_k)), mk_var(S_B))));
    HoExpr *step = mk_app2(SIG_CURRY_2, SIG_INT_TO_INT, mk_var(S_ADD), mk_var(S_N), mk_var(S_ACC));
    HoExpr *fold_body = mk_let(S_N, mk_fst(mk_var(S_P)),
        mk_let(S_ACC, mk_snd(mk_var(S_P)),
            mk_if(mk_binop(BIN_EQ, mk_var(S_N), mk_int(0)),
                mk_var(S_ACC),
                mk_app(SIG_PAIR_TO_INT, mk_var(S_FOLD),
                    mk_pair(mk_binop(BIN_SUB, mk_var(S_N), mk_int(1)), step)))));
    return mk_let(S_ADD, add_k,
        mk_letrec(S_FOLD, mk_lam(S_P, SIG_PAIR_TO_INT, fold_body),
            mk_app(SIG_PAIR_TO_INT, mk_var(S_FOLD), mk_pair(mk_int(n_val), mk_int(13)))));
}

/* 5. Dynamic closure selection via conditional + iterative higher-order pipeline */
static HoExpr *prog_iter_closures(int64_t n_val) {
    HoExpr *g_true = mk_lam(S_X, SIG_INT_TO_INT,
        mk_app(SIG_INT_TO_INT, mk_var(S_F), mk_binop(BIN_ADD, mk_var(S_X), mk_var(S_N))));
    HoExpr *g_false = mk_lam(S_X, SIG_INT_TO_INT,
        mk_app(SIG_INT_TO_INT, mk_var(S_F),
            mk_binop(BIN_ADD, mk_binop(BIN_MUL, mk_var(S_X), mk_int(2)), mk_int(1))));
    HoExpr *g_sel = mk_if(mk_binop(BIN_LT, mk_var(S_N), mk_int(5)), g_true, g_false);
    HoExpr *iter_body = mk_let(S_N, mk_fst(mk_var(S_P)),
        mk_let(S_F, mk_snd(mk_var(S_P)),
            mk_if(mk_binop(BIN_EQ, mk_var(S_N), mk_int(0)),
                mk_app(SIG_INT_TO_INT, mk_var(S_F), mk_int(10)),
                mk_let(S_G, g_sel,
                    mk_app(SIG_PAIR_TO_INT, mk_var(S_ITER),
                        mk_pair(mk_binop(BIN_SUB, mk_var(S_N), mk_int(1)), mk_var(S_G)))))));
    HoExpr *base_fn = mk_lam(S_Z, SIG_INT_TO_INT,
        mk_binop(BIN_ADD, mk_binop(BIN_MUL, mk_var(S_Z), mk_var(S_Z)), mk_int(3)));
    return mk_letrec(S_ITER, mk_lam(S_P, SIG_PAIR_TO_INT, iter_body),
        mk_app(SIG_PAIR_TO_INT, mk_var(S_ITER), mk_pair(mk_int(n_val), base_fn)));
}

int32_t build_ho_program_suite(HoProgram *out, int32_t max_progs) {
    g_next_ho_id = 1;
    int32_t n = 0;
    if (n < max_progs) { out[n++] = (HoProgram){ prog_cps_fact(10, 7), 1 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_cps_fact(12, 19), 2 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_cps_fib(10), 3 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_cps_fib(12), 4 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_church_arith(2, 3, 3), 5 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_church_arith(2, 2, 4), 6 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_ho_fold(20, 7), 7 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_ho_fold(30, 11), 8 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_iter_closures(10), 9 }; }
    if (n < max_progs) { out[n++] = (HoProgram){ prog_iter_closures(14), 10 }; }
    return n;
}
