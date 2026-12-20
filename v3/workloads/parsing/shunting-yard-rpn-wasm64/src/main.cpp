#include "rpn.hpp"
#include "glorp_shim.h"
#include "tinyexpr.h"
#include <math.h>
#include <stdint.h>

static RpnProgram g_prog;
static RpnProgram g_compiled[8];

static uint64_t quantize_f64(double v) {
    if (isnan(v)) return 0x7ff8000000000000ULL;
    if (v == 0.0) return 0; // normalize -0.0
    int64_t q = static_cast<int64_t>(v * 1048576.0 + (v >= 0.0 ? 0.5 : -0.5));
    return static_cast<uint64_t>(q);
}

static bool verify_against_tinyexpr(uint64_t *checksum) {
    double vx = 3.25, vy = -1.5, vz = 7.0;
    VarBinding vars[3] = {
        {"x", vx},
        {"y", vy},
        {"z", vz},
    };
    te_variable te_vars[3] = {
        {"x", &vx, TE_VARIABLE, nullptr},
        {"y", &vy, TE_VARIABLE, nullptr},
        {"z", &vz, TE_VARIABLE, nullptr},
    };

    const char *arith_exprs[] = {
        "-x + y * -2.0",
        "2 ^ 3 ^ 2",
        "-(3 + 4) * (5 - -2) / 7",
        "abs(y) * sqrt(x * x + z * z)",
        "sin(x * 0.5) + cos(y * 1.25) - pow(1.5, 3)",
        "floor(x * 3.7) + ceil(y * 2.1)",
        "pi() * (x - y) ^ 2",
        "-( -x + -y ) * (z / (x + 0.75))",
    };

    for (const char *expr : arith_exprs) {
        if (!compile_infix_to_rpn(expr, vars, 3, &g_prog)) return false;
        double rpn_val = 0.0;
        if (!eval_rpn(&g_prog, vars, 3, &rpn_val)) return false;

        int err = 0;
        te_expr *te = te_compile(expr, te_vars, 3, &err);
        if (!te || err != 0) return false;
        double te_val = te_eval(te);
        te_free(te);

        if (fabs(rpn_val - te_val) > 1e-9) return false;
        *checksum = glorp_fnv1a64_u64(*checksum, hash_rpn_bytecode(&g_prog));
        *checksum = glorp_fnv1a64_u64(*checksum, quantize_f64(rpn_val));
    }

    // Check unary minus precedence over ^ : -2^2 == -(2^2) = -4 in standard math
    // Note: in our precedence table POW=8 > NEG=7, so -2^2 = -(2^2) = -4
    if (!compile_infix_to_rpn("-2^2", vars, 3, &g_prog)) return false;
    double pval = 0.0;
    if (!eval_rpn(&g_prog, vars, 3, &pval)) return false;
    if (fabs(pval - (-4.0)) > 1e-12) return false;

    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t checksum = glorp_fnv1a64_init();

    if (!verify_against_tinyexpr(&checksum)) {
        return 0xDEAD0001ULL;
    }

    const char *formulas[] = {
        "select(x > 0 && !(y == 0), clamp(fma(x, y, z), -10, 50), min(x, y, z, -5))",
        "sum(1, max(x, y, 2.5), min(z, x + y, 10.0), -abs(y))",
        "(x >= 1.0 && y <= 0.0) || (z % 3 == 1 && !(x < 0))",
        "clamp(sin(x) * cos(y) + pow(2, min(3, z)), -2.5, 9.5)",
        "fma(-x, -y, select(z > 5, sqrt(z + 2), pi()))",
        "!false && (true || x < -100) && (x + y * 2 != z)",
        "sum(min(1, 2, 3, 4), max(-5, -2, -9), clamp(x - y, 0, 4), fma(2, 3, -1))",
        "((x * 2 - y) / (abs(z) + 1.5)) ^ 2 + floor(x + 0.5) - ceil(y)",
    };

    constexpr size_t NFORM = sizeof(formulas) / sizeof(formulas[0]);
    VarBinding env[3] = {{"x", 0.0}, {"y", 0.0}, {"z", 0.0}};

    for (size_t i = 0; i < NFORM; i++) {
        if (!compile_infix_to_rpn(formulas[i], env, 3, &g_compiled[i])) {
            return 0xDEAD0002ULL;
        }
        checksum = glorp_fnv1a64_u64(checksum, hash_rpn_bytecode(&g_compiled[i]));
    }

    // Evaluate all compiled RPN bytecode programs across 64 deterministic environments
    uint64_t rng = 0x123456789abcdef0ULL;
    for (int step = 0; step < 64; step++) {
        env[0].value = static_cast<double>(static_cast<int64_t>(glorp_splitmix64(&rng) % 2001) - 1000) / 100.0;
        env[1].value = static_cast<double>(static_cast<int64_t>(glorp_splitmix64(&rng) % 2001) - 1000) / 100.0;
        env[2].value = static_cast<double>(static_cast<int64_t>(glorp_splitmix64(&rng) % 1001)) / 50.0;

        for (size_t i = 0; i < NFORM; i++) {
            double out = 0.0;
            if (!eval_rpn(&g_compiled[i], env, 3, &out)) {
                return 0xDEAD0003ULL;
            }
            checksum = glorp_fnv1a64_u64(checksum, quantize_f64(out));
        }
    }

    // Verify invalid expression rejections
    const char *bad_exprs[] = {
        "1 + * 2",
        "min()",
        "clamp(1, 2)",
        "unknown_fn(1)",
        "(1 + 2",
        "1 + 2)",
        "1, 2",
    };
    for (const char *b : bad_exprs) {
        if (compile_infix_to_rpn(b, env, 3, &g_prog)) {
            return 0xDEAD0004ULL;
        }
    }

    return checksum;
}
