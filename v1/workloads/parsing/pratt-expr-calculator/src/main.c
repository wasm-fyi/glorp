#include "glorp_shim.h"
#include "lexer.h"
#include "pratt.h"
#include "eval.h"

static const char *KAT_PROG =
    "a = 2 ** 3 ** 2;\n"                     /* 512 (right-assoc **) */
    "b = -2 ** 2;\n"                         /* -4 (unary - weaker than **) */
    "c = 1 ? 2 : 3 ? 4 : 5;\n"               /* 2 */
    "d = 0 ? 2 : 1 ? 4 : 5;\n"               /* 4 (right-assoc ternary) */
    "arr = [10, 20, 30, 40];\n"
    "i = 1;\n"
    "e = arr[i++] + ++arr[2] + clamp(powi(2, 5), 0, 25);\n" /* 20 + 31 + 25 = 76, i=2 */
    "f = (i == 2 && a == 512) ? min(sum(arr), len(arr) * 30) : -1;\n";

static const char *CORPUS_PROGS[3] = {
    "xs = [3, 7, 11, 19, 23, 29];\n"
    "k = 0;\n"
    "r0 = xs[k++] * 2 ** 3 + xs[k++] ** 2;\n"
    "r1 = (r0 > 50) ? clamp(mix(r0, xs[4]), 10, 999999) : abs(-r0);\n"
    "r2 = (r1 << 2) ^ ((xs[5] & 15) | 0x10);\n",

    "m = [1, 2, 4, 8, 16, 32];\n"
    "idx = 2;\n"
    "v0 = m[idx]++ + ++m[idx + 1] + m[0]--;\n"
    "v1 = (v0 >= 10 && !(v0 == 0)) ? powi(2, 4) ** 2 : 0;\n"
    "v2 = sum(m) + max(v0, v1) - min(m[1], m[5]);\n",

    "base = 5;\n"
    "t0 = [base ** 2, base ** 3, (base + 1) ** 2, ~base & 0xff];\n"
    "t1 = (t0[1] > 100) ? (t0[2] < 40 ? t0[0] + t0[2] : t0[3]) : -1;\n"
    "t2 = mix(t1, sum(t0)) + len(t0) * 17;\n"
};

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t digest = glorp_fnv1a64_init();

    /* KAT verification */
    TokenStream ts;
    lex_dsl(KAT_PROG, &ts);
    uint32_t stmt_cnt = 0, parse_errs = 0;
    AstNode **stmts = pratt_parse_program(&ts, &stmt_cnt, &parse_errs);
    if (ts.lex_errors != 0 || parse_errs != 0 || stmt_cnt != 8) {
        return 0xDEAD0001ULL;
    }

    EvalEnv *env = eval_env_create();
    int64_t vals[8] = {0};
    for (uint32_t i = 0; i < stmt_cnt; i++) {
        vals[i] = eval_ast(env, stmts[i]).scalar;
        digest = glorp_fnv1a64_u64(digest, pratt_hash_ast(stmts[i]));
        digest = glorp_fnv1a64_u64(digest, (uint64_t)vals[i]);
    }
    if (env->eval_errors != 0) return 0xDEAD0002ULL;
    if (vals[0] != 512 || vals[1] != -4 || vals[2] != 2 || vals[3] != 4 || vals[6] != 76 || vals[7] != 101) {
        return 0xDEAD0003ULL;
    }

    /* Corpus rounds */
    for (int round = 0; round < 24; round++) {
        const char *prog = CORPUS_PROGS[round % 3];
        TokenStream cts;
        lex_dsl(prog, &cts);
        uint32_t c_cnt = 0, c_errs = 0;
        AstNode **c_stmts = pratt_parse_program(&cts, &c_cnt, &c_errs);
        if (cts.lex_errors != 0 || c_errs != 0) {
            return 0xDEAD0100ULL + (uint64_t)round;
        }
        EvalEnv *cenv = eval_env_create();
        for (uint32_t j = 0; j < c_cnt; j++) {
            DslValue dv = eval_ast(cenv, c_stmts[j]);
            digest = glorp_fnv1a64_u64(digest, pratt_hash_ast(c_stmts[j]));
            digest = glorp_fnv1a64_u64(digest, (uint64_t)dv.scalar);
        }
        if (cenv->eval_errors != 0) {
            return 0xDEAD0200ULL + (uint64_t)round;
        }
    }

    return digest;
}
