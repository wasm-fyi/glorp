#include "gk15.h"
#include "xxhash.h"

static inline int64_t qround(double v) {
    return (int64_t)(v >= 0.0 ? (v + 0.5) : (v - 0.5));
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    struct ProblemSpec {
        IntegrandKind kind;
        double a;
        double b;
    };

    static const struct ProblemSpec specs[6] = {
        { INTEG_LORENTZIAN,    0.0,    1.0 },
        { INTEG_OSCILLATORY,   0.0,    2.5 },
        { INTEG_ENDPOINT_SING, 1.0e-8, 1.0 },
        { INTEG_GIBBS_KINK,    0.0,    1.0 },
        { INTEG_CHIRP,         0.0,    1.0 },
        { INTEG_MULTI_GAUSS,   0.0,    1.0 }
    };

    uint64_t acc = glorp_fnv1a64_init();
    for (int i = 0; i < 6; i++) {
        QuadResult res = gk15_integrate_adaptive(specs[i].kind, specs[i].a, specs[i].b,
                                                 1.0e-11, 1.0e-11, 180);
        int64_t vals[6];
        vals[0] = qround(res.integral * 1e9);
        vals[1] = qround(res.err_est * 1e12);
        vals[2] = (int64_t)res.evals;
        vals[3] = (int64_t)res.subdivisions;
        vals[4] = (int64_t)res.heap_fp;
        vals[5] = (int64_t)(i + 1);

        uint64_t h = XXH64(vals, sizeof(vals), (uint64_t)(i + 101));
        acc = glorp_fnv1a64_u64(acc, h);
    }

    return acc;
}
