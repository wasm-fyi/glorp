#include "gmm_em.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    FcsDataset *ds = (FcsDataset *)glorp_malloc(sizeof(FcsDataset));
    GmmModel *model = (GmmModel *)glorp_malloc(sizeof(GmmModel));

    fcs_synthesize_and_transform(ds);
    gmm_init_kmeans_pp(model, ds);
    gmm_fit_em(model, ds, 18);
    gmm_assign_gates(model, ds);

    uint64_t digest = glorp_fnv1a64_init();
    digest = glorp_fnv1a64_u64(digest, (uint64_t)model->em_iters);
    digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)(model->total_ll * 100.0));

    for (int32_t k = 0; k <= GMM_K; ++k) {
        digest = glorp_fnv1a64_u64(digest, (uint64_t)model->gate_counts[k]);
    }
    for (int32_t k = 0; k < GMM_K; ++k) {
        // Nontrapping float-to-int conversions in centroid & MFI quantization
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int32_t)(model->pi[k] * 10000.0f));
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int32_t)(model->log_det[k] * 1000.0f));
        for (int32_t d = 0; d < FCS_DIM; ++d) {
            digest = glorp_fnv1a64_u64(digest, (uint64_t)(int32_t)(model->mu[k][d] * 1000.0f));
            digest = glorp_fnv1a64_u64(digest, (uint64_t)(int32_t)(model->gate_mfi[k][d] * 1000.0f));
        }
    }

    uint64_t assign_hash = XXH64(model->assigned, sizeof(model->assigned), 0x6AA7E001ULL);
    digest = glorp_fnv1a64_u64(digest, assign_hash);
    return digest;
}
