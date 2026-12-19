#include "xor_sat.h"
#include "xxhash.h"

static bool brute_force_sat_exists(const XorCnfProblem *p) {
    uint8_t model[MAX_VARS];
    uint32_t limit = 1U << p->n_vars;
    for (uint32_t m = 0; m < limit; m++) {
        for (int v = 0; v < p->n_vars; v++) {
            model[v] = (uint8_t)((m >> v) & 1U);
        }
        if (verify_xor_cnf_model(p, model)) {
            return true;
        }
    }
    return false;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    XorCnfProblem suite[5];
    int count = build_benchmark_suite(suite, 5);

    uint64_t acc[64];
    int acc_len = 0;

    for (int i = 0; i < count; i++) {
        const XorCnfProblem *prob = &suite[i];
        SolveStats stats = solve_xor_cnf(prob);

        if (stats.sat != prob->expected_sat) {
            __builtin_trap();
        }
        if (stats.sat && !verify_xor_cnf_model(prob, stats.model)) {
            __builtin_trap();
        }
        if (prob->brute_force_check) {
            bool bf = brute_force_sat_exists(prob);
            if (bf != stats.sat) {
                __builtin_trap();
            }
        }

        acc[acc_len++] = (uint64_t)prob->n_vars;
        acc[acc_len++] = (uint64_t)(stats.sat ? 1 : 0);
        acc[acc_len++] = stats.decisions;
        acc[acc_len++] = stats.conflicts;
        acc[acc_len++] = stats.cnf_props;
        acc[acc_len++] = stats.xor_props;
        acc[acc_len++] = stats.gauss_runs;
        acc[acc_len++] = stats.row_xors;

        uint64_t model_words[MAX_WORDS] = {0};
        if (stats.sat) {
            for (int v = 0; v < prob->n_vars; v++) {
                if (stats.model[v]) {
                    model_words[v >> 6] |= (1ULL << (v & 63));
                }
            }
        }
        for (int w = 0; w < prob->n_words; w++) {
            acc[acc_len++] = model_words[w];
        }
    }

    return (uint64_t)XXH64(acc, (size_t)acc_len * sizeof(uint64_t), 0x9E3779B97F4A7C15ULL);
}
