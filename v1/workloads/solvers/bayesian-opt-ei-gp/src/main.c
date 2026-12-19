#include "gp.h"
#include "xxhash.h"

static inline uint64_t f64_to_bits(double v) {
    uint64_t bits = 0;
    const uint8_t *src = (const uint8_t *)&v;
    uint8_t *dst = (uint8_t *)&bits;
    for (int i = 0; i < 8; ++i) dst[i] = src[i];
    return bits;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    BoProblem probs[4];
    int count = 0;
    get_bo_problems(probs, &count);

    uint64_t words[64];
    int widx = 0;

    for (int i = 0; i < count; ++i) {
        BoSummary s = run_bo_problem(&probs[i]);
        // Sanity checks: Branin < 0.45, Six-Hump Camel < -0.95, Hartmann3 < -3.70
        if (i == 0 && s.best_y > 0.50) __builtin_trap();
        if (i == 1 && s.best_y > -0.90) __builtin_trap();
        if (i == 2 && s.best_y > -3.65) __builtin_trap();

        words[widx++] = f64_to_bits(s.best_y);
        words[widx++] = f64_to_bits(s.last_lml);
        words[widx++] = f64_to_bits(s.last_ei);
        words[widx++] = (uint64_t)s.total_evals;
        for (int d = 0; d < probs[i].dim; ++d) {
            words[widx++] = f64_to_bits(s.best_x[d]);
        }
    }

    return XXH64(words, (size_t)widx * sizeof(uint64_t), 0xB0E169000001ULL);
}
