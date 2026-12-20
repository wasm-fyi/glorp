#include "inet.h"
#include "glorp_shim.h"
#include "xxhash.h"

/* Small lambda/arithmetic AST compiled into a symmetric Interaction Net graph. */
typedef enum {
    TERM_VAR = 0,
    TERM_NUM = 1,
    TERM_LAM = 2,
    TERM_APP = 3,
    TERM_BIN = 4
} TermKind;

typedef struct {
    uint8_t kind;
    int8_t  op;      /* BinOpKind for TERM_BIN, or signed bias delta */
    int16_t level;   /* binder depth */
    int32_t val;     /* literal or de Bruijn index */
    uint32_t left;   /* body / fn / lhs */
    uint32_t right;  /* arg / rhs */
} Term;

#define MAX_TERMS 512
#define MAX_ENV   32

typedef struct {
    Term nodes[MAX_TERMS];
    uint32_t count;
} TermArena;

static uint32_t mk_var(TermArena *a, int32_t idx) {
    uint32_t id = a->count++;
    a->nodes[id] = (Term){TERM_VAR, 0, 0, idx, 0, 0};
    return id;
}

static uint32_t mk_num(TermArena *a, int32_t v) {
    uint32_t id = a->count++;
    a->nodes[id] = (Term){TERM_NUM, 0, 0, v, 0, 0};
    return id;
}

static uint32_t mk_lam(TermArena *a, int16_t lvl, uint32_t body) {
    uint32_t id = a->count++;
    a->nodes[id] = (Term){TERM_LAM, 0, lvl, 0, body, 0};
    return id;
}

static uint32_t mk_app(TermArena *a, uint32_t fn, uint32_t arg) {
    uint32_t id = a->count++;
    a->nodes[id] = (Term){TERM_APP, 0, 0, 0, fn, arg};
    return id;
}

static uint32_t mk_bin(TermArena *a, BinOpKind op, uint32_t l, uint32_t r) {
    uint32_t id = a->count++;
    a->nodes[id] = (Term){TERM_BIN, (int8_t)op, 0, 0, l, r};
    return id;
}

/* Tracks open binder ports and inserts DUP sharing trees when a variable is used multiple times. */
typedef struct {
    PortRef ports[MAX_ENV];
    int16_t levels[MAX_ENV];
    uint32_t depth;
} EnvStack;

static PortRef compile_term(const TermArena *a, uint32_t id, INet *net, EnvStack *env, int16_t *dup_lvl) {
    const Term *t = &a->nodes[id];
    switch (t->kind) {
        case TERM_VAR: {
            int32_t slot = (int32_t)env->depth - 1 - t->val;
            if (slot < 0 || slot >= MAX_ENV) {
                uint32_t e = inet_alloc(net, AGENT_ERA, 0);
                return pack_port(e, 0);
            }
            PortRef existing = env->ports[slot];
            if (existing == PORT_NONE) {
                /* First use: allocate a temporary root-like wire? We connect directly by replacing slot */
                /* We use a 1-slot DUP trick or track deferred binder attachment */
                uint32_t d = inet_alloc(net, AGENT_DUP, 2);
                net->cells[d].level = (*dup_lvl)++;
                /* Initialize port[1] as ERA? No, attach directly on first use via ERA-less placeholder */
                env->ports[slot] = pack_port(d, 0);
                return pack_port(d, 1);
            } else {
                /* Variable already used! Splice a DUP node onto its wire */
                uint32_t old_cell = port_cell(existing);
                uint32_t old_port = port_idx(existing);
                if (net->cells[old_cell].kind == AGENT_DUP && net->cells[old_cell].port[2] == PORT_NONE) {
                    /* Second use of the initial DUP placeholder */
                    env->ports[slot] = pack_port(old_cell, 2);
                    return pack_port(old_cell, 2);
                }
                uint32_t d = inet_alloc(net, AGENT_DUP, 2);
                net->cells[d].level = (*dup_lvl)++;
                /* Rewire old endpoint -> d.port[0], old_cell.port[old_port] -> d.port[1] */
                PortRef peer = net->cells[old_cell].port[old_port];
                if (peer != PORT_NONE) {
                    inet_connect(net, port_cell(peer), port_idx(peer), d, 0);
                }
                inet_connect(net, old_cell, old_port, d, 1);
                return pack_port(d, 2);
            }
        }
        case TERM_NUM: {
            uint32_t n = inet_alloc(net, AGENT_NUM, 0);
            net->cells[n].value = t->val;
            return pack_port(n, 0);
        }
        case TERM_LAM: {
            uint32_t lam = inet_alloc(net, AGENT_CON, 2);
            net->cells[lam].level = t->level;
            uint32_t slot = env->depth++;
            env->ports[slot] = PORT_NONE;
            env->levels[slot] = t->level;

            PortRef body_ref = compile_term(a, t->left, net, env, dup_lvl);
            inet_connect(net, lam, 2, port_cell(body_ref), port_idx(body_ref));

            PortRef var_uses = env->ports[slot];
            env->depth--;

            if (var_uses == PORT_NONE) {
                /* Unused bound variable -> ERA */
                uint32_t era = inet_alloc(net, AGENT_ERA, 0);
                inet_connect(net, lam, 1, era, 0);
            } else {
                uint32_t vc = port_cell(var_uses);
                if (net->cells[vc].kind == AGENT_DUP && net->cells[vc].port[2] == PORT_NONE) {
                    /* Used exactly once: bypass the placeholder DUP */
                    PortRef only_consumer = net->cells[vc].port[1];
                    inet_free(net, vc);
                    if (only_consumer != PORT_NONE) {
                        inet_connect(net, lam, 1, port_cell(only_consumer), port_idx(only_consumer));
                    }
                } else {
                    /* Used >=2 times: vc.0 is the root of the DUP sharing tree */
                    inet_connect(net, lam, 1, vc, 0);
                }
            }
            return pack_port(lam, 0);
        }
        case TERM_APP: {
            uint32_t app = inet_alloc(net, AGENT_CON, 2);
            PortRef fn_ref = compile_term(a, t->left, net, env, dup_lvl);
            PortRef arg_ref = compile_term(a, t->right, net, env, dup_lvl);
            inet_connect(net, app, 0, port_cell(fn_ref), port_idx(fn_ref));
            inet_connect(net, app, 1, port_cell(arg_ref), port_idx(arg_ref));
            return pack_port(app, 2);
        }
        case TERM_BIN: {
            uint32_t op = inet_alloc(net, AGENT_OP, 2);
            net->cells[op].op_tag = t->op;
            PortRef l_ref = compile_term(a, t->left, net, env, dup_lvl);
            PortRef r_ref = compile_term(a, t->right, net, env, dup_lvl);
            inet_connect(net, op, 0, port_cell(l_ref), port_idx(l_ref));
            inet_connect(net, op, 1, port_cell(r_ref), port_idx(r_ref));
            return pack_port(op, 2);
        }
        default: {
            uint32_t e = inet_alloc(net, AGENT_ERA, 0);
            return pack_port(e, 0);
        }
    }
}

/* Build Church numeral n: λf. λx. f^n(x) */
static uint32_t mk_church(TermArena *a, uint32_t n) {
    uint32_t body = mk_var(a, 0);
    for (uint32_t i = 0; i < n; i++) {
        body = mk_app(a, mk_var(a, 1), body);
    }
    return mk_lam(a, 2, mk_lam(a, 1, body));
}

static uint64_t eval_program(uint32_t seed, uint32_t variant) {
    TermArena *arena = (TermArena *)glorp_calloc(1, sizeof(TermArena));
    uint32_t expr = 0;

    if (variant == 0) {
        /* Optimal sharing test: ((λx. (x + x) * (x + x)) (base + 7)) */
        uint32_t base = mk_bin(arena, OP_ADD, mk_num(arena, (int32_t)(seed & 63)), mk_num(arena, 7));
        uint32_t x2 = mk_bin(arena, OP_ADD, mk_var(arena, 0), mk_var(arena, 0));
        uint32_t x4 = mk_bin(arena, OP_MUL, x2, mk_bin(arena, OP_ADD, mk_var(arena, 0), mk_var(arena, 0)));
        uint32_t fn = mk_lam(arena, 1, x4);
        expr = mk_app(arena, fn, base);
    } else if (variant == 1) {
        /* Church numeral composition applied to arithmetic: (C3 (λz. z * 2 + 1)) seed */
        uint32_t c3 = mk_church(arena, 3 + (seed % 3));
        uint32_t step = mk_lam(arena, 3,
            mk_bin(arena, OP_ADD,
                mk_bin(arena, OP_MUL, mk_var(arena, 0), mk_num(arena, 2)),
                mk_num(arena, 1)));
        uint32_t applied = mk_app(arena, mk_app(arena, c3, step), mk_num(arena, (int32_t)(seed % 17) + 1));
        expr = applied;
    } else if (variant == 2) {
        /* Higher-order squaring via Church 2 applied to (λn. (λy. y + y) n) */
        uint32_t c2 = mk_church(arena, 2);
        uint32_t dbl = mk_lam(arena, 4, mk_bin(arena, OP_ADD, mk_var(arena, 0), mk_var(arena, 0)));
        uint32_t wrap = mk_lam(arena, 5, mk_app(arena, dbl, mk_var(arena, 0)));
        uint32_t res = mk_app(arena, mk_app(arena, c2, wrap), mk_num(arena, (int32_t)(seed & 31) + 3));
        expr = mk_bin(arena, OP_XOR, res, mk_num(arena, 0x5A));
    } else {
        /* Nested K/S-like combinator with erasure + sharing */
        uint32_t k_unused = mk_lam(arena, 1, mk_lam(arena, 2, mk_var(arena, 1)));
        uint32_t dead = mk_bin(arena, OP_MUL, mk_num(arena, 99), mk_num(arena, 77));
        uint32_t live = mk_bin(arena, OP_SUB, mk_num(arena, (int32_t)(seed & 127) + 50), mk_num(arena, 19));
        uint32_t picked = mk_app(arena, mk_app(arena, k_unused, live), dead);
        uint32_t sq = mk_lam(arena, 3, mk_bin(arena, OP_MUL, mk_var(arena, 0), mk_var(arena, 0)));
        expr = mk_app(arena, sq, picked);
    }

    INet *net = inet_create();
    EnvStack env = {0};
    int16_t dup_lvl = 10;
    PortRef out = compile_term(arena, expr, net, &env, &dup_lvl);
    inet_connect(net, net->root_cell, 0, port_cell(out), port_idx(out));

    inet_reduce(net, 10000);

    bool ok = false;
    int32_t val = inet_read_root_int(net, &ok);

    /* Saturating float-to-int conversion of weighted graph work */
    double efficiency = (net->weighted_work * 13.37) / (double)(net->steps + 1);
    int32_t sat_score = __builtin_wasm_trunc_saturate_s_i32_f64(efficiency * 1024.0);

    uint64_t summary[6] = {
        (uint64_t)(uint32_t)val,
        (uint64_t)ok,
        net->steps,
        (net->annihilations << 16) ^ net->commutations,
        (net->erasures << 16) ^ net->arith_ops,
        (uint64_t)(uint32_t)sat_score
    };
    return XXH64(summary, sizeof(summary), 0x9e3779b97f4a7c15ULL ^ seed);
}

uint64_t run_lambda_suite(void) {
    uint64_t acc[24];
    for (uint32_t i = 0; i < 24; i++) {
        glorp_heap_reset();
        acc[i] = eval_program(i * 17u + 5u, i % 4u);
    }
    return XXH64(acc, sizeof(acc), 0x20261218ULL);
}
