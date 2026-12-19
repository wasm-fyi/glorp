#include "tnf.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    TnfWorkspace* ws = build_metagenome_contigs(0x544E4642494E0001ULL);

    XXH64_state_t* xxh = XXH64_createState();
    XXH64_reset(xxh, 0x9988776655443322ULL);

    int64_t metrics[2] = {
        (int64_t)(ws->mean_silhouette * 100000.0),
        (int64_t)(ws->ari_score * 100000.0)
    };
    XXH64_update(xxh, metrics, sizeof(metrics));
    XXH64_update(xxh, ws->sim_hist, sizeof(ws->sim_hist));
    XXH64_update(xxh, ws->pred_bin, sizeof(ws->pred_bin));

    for (int i = 0; i < NUM_CONTIGS; ++i) {
        int32_t v0 = (int32_t)(ws->tnf_vecs[i][0] * 10000.0f);
        int32_t v135 = (int32_t)(ws->tnf_vecs[i][TNF_DIM - 1] * 10000.0f);
        int32_t pair[2] = { v0, v135 };
        XXH64_update(xxh, pair, sizeof(pair));
    }

    uint64_t digest = XXH64_digest(xxh);
    XXH64_freeState(xxh);
    return digest;
}
