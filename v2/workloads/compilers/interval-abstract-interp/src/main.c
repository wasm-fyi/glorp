#include "glorp_shim.h"
#include "xxhash.h"
#include "domain.h"
#include "cfg.h"
#include "analyzer.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    IRCFG *cfg = (IRCFG *)glorp_malloc(sizeof(IRCFG));
    AbsEnv *envs = (AbsEnv *)glorp_malloc(sizeof(AbsEnv) * MAX_BLOCKS);
    if (!cfg || !envs) return 0xDEAD0001ULL;

    uint64_t h = glorp_fnv1a64_init();
    uint64_t rng = 0x517cc1b727220a95ULL;

    for (int round = 0; round < 10; round++) {
        for (int kind = 0; kind < 6; kind++) {
            int seed = round * 11 + kind;
            build_abs_corpus(cfg, kind, seed);

            AnalysisStats st = analyze_and_elim_bounds(cfg, envs);

            /* Safety & precision invariants */
            if (kind == 3) {
                /* Off-by-one unsafe loop MUST retain its unsafe bounds check! */
                if (st.eliminated_checks != 0 || st.retained_checks == 0) {
                    return 0xDEAD2000ULL | (uint64_t)kind;
                }
            } else {
                /* All safe cases (0, 1, 2, 4, 5) must prove and eliminate their checks! */
                if (st.eliminated_checks == 0 || st.retained_checks != 0) {
                    return 0xDEAD3000ULL | (uint64_t)kind;
                }
                if (kind == 1 && st.aligned4_proofs == 0) {
                    return 0xDEAD4000ULL | (uint64_t)kind;
                }
            }

            /* Concrete execution validation: zero violations on any eliminated check */
            int32_t p0 = (kind == 0) ? (16 + (seed & 31))
                       : (kind == 2) ? (int32_t)(glorp_splitmix64(&rng) % 200)
                       : (int32_t)(glorp_splitmix64(&rng) % 120) - 20;
            EvalResult er = cfg_eval(cfg, &p0, 1);
            if (er.elim_violations != 0) {
                return 0xDEAD5000ULL | (uint64_t)kind;
            }

            h = glorp_fnv1a64_u64(h, (uint64_t)er.checksum);
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)st.eliminated_checks);
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)st.retained_checks);
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)st.aligned4_proofs);

            for (int b = 0; b < cfg->n_blocks; b++) {
                if (!envs[b].reachable) continue;
                h = XXH64(envs[b].vars, (size_t)cfg->n_vars * sizeof(AbsVal), h);
            }
        }
    }

    return h;
}
