#include "firth_gwas.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    GwasCohort* cohort = generate_gwas_cohort(0x47574153CAFE1337ULL);
    SnpWaldResult* results = (SnpWaldResult*)glorp_calloc(GWAS_M, sizeof(SnpWaldResult));

    GwasSummary summary = run_gwas_scan(cohort, results);

    XXH64_state_t* xxh = XXH64_createState();
    XXH64_reset(xxh, 0x1020304050607080ULL);

    int64_t lgc_q = (int64_t)(summary.lambda_gc * 100000.0);
    XXH64_update(xxh, &lgc_q, sizeof(lgc_q));
    XXH64_update(xxh, &summary.significant_hits, sizeof(summary.significant_hits));
    XXH64_update(xxh, summary.manhattan_bins, sizeof(summary.manhattan_bins));

    for (int m = 0; m < GWAS_M; ++m) {
        int32_t rec[6] = {
            (int32_t)(results[m].beta * 10000.0),
            (int32_t)(results[m].se * 10000.0),
            (int32_t)(results[m].wald_chi2 * 1000.0),
            (int32_t)(results[m].neg_log10_p * 1000.0),
            results[m].iters,
            results[m].converged
        };
        XXH64_update(xxh, rec, sizeof(rec));
    }

    uint64_t digest = XXH64_digest(xxh);
    XXH64_freeState(xxh);
    return digest;
}
