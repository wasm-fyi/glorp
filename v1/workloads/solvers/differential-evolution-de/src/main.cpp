#include "jade.hpp"
#include "objectives.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static uint64_t hashDouble(uint64_t h, double v) {
    int64_t q = (int64_t)floor(v * 1e6 + 0.5);
    return XXH64(&q, sizeof(q), h);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    struct SuiteCase {
        ObjKind kind;
        uint32_t dim;
        uint32_t popSize;
        uint32_t gens;
        uint64_t seed;
    };

    const SuiteCase cases[] = {
        {ObjKind::Rastrigin,  10, 56, 150, 0x1010202030304040ULL},
        {ObjKind::Ackley,     12, 56, 140, 0x2020303040405050ULL},
        {ObjKind::Rosenbrock, 10, 56, 160, 0x3030404050506060ULL},
        {ObjKind::Griewank,   16, 60, 140, 0x4040505060607070ULL},
        {ObjKind::Schwefel,   12, 56, 150, 0x5050606070708080ULL},
        {ObjKind::Levy,       12, 56, 150, 0x6060707080809090ULL}
    };

    uint64_t acc = 0x9e3779b97f4a7c15ULL;
    for (uint32_t c = 0; c < 6; c++) {
        ProblemSpec spec{};
        initProblemSpec(spec, cases[c].kind, cases[c].dim, cases[c].seed ^ 0xA5A5A5A5ULL);

        JadeConfig cfg{cases[c].popSize, cases[c].gens, 0.12, 0.1, cases[c].seed};
        JadeResult r = runJade(spec, cfg);

        // Verify substantial optimization progress over initial random population
        if (!(r.finalBest < r.initBest * 0.25) || isnan(r.finalBest)) {
            __builtin_trap();
        }

        acc = hashDouble(acc, r.finalBest);
        acc = hashDouble(acc, r.finalMuF);
        acc = hashDouble(acc, r.finalMuCR);
        acc = XXH64(&r.evaluations, sizeof(r.evaluations), acc);
        acc = XXH64(&r.archiveSize, sizeof(r.archiveSize), acc);
        for (uint32_t j = 0; j < spec.dim; j++) {
            acc = hashDouble(acc, r.bestVec[j]);
        }
    }

    return acc;
}
