#include "hunt_szymanski.h"

static void gen_sparse_pair(
    uint16_t *a,
    uint16_t *b,
    int32_t len,
    int32_t alphabet,
    int32_t anchor_stride,
    uint64_t seed)
{
    uint64_t rng = seed;
    for (int32_t i = 0; i < len; ++i) {
        a[i] = (uint16_t)(glorp_splitmix64(&rng) % (uint64_t)alphabet);
        if (anchor_stride > 0 && (i % anchor_stride) == 0 && i + 2 < len) {
            /* Inject shifted/noisy homologous anchor tokens */
            b[i] = a[i];
        } else {
            b[i] = (uint16_t)(glorp_splitmix64(&rng) % (uint64_t)alphabet);
        }
    }
    /* Apply small deterministic indels to b */
    for (int32_t i = 1; i + 1 < len; i += 29) {
        uint16_t t = b[i];
        b[i] = b[i + 1];
        b[i + 1] = t;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    const int32_t OUT_CAP = 4096;
    uint16_t *out_lcs = (uint16_t *)glorp_malloc((size_t)OUT_CAP * sizeof(uint16_t));

    /* Phase 1: Cross-check Hunt-Szymanski against classic O(nm) DP on medium instances */
    for (int32_t sc = 0; sc < 4; ++sc) {
        int32_t len = 180 + sc * 40;
        int32_t alpha = 32 + sc * 48;
        uint16_t *a = (uint16_t *)glorp_malloc((size_t)len * sizeof(uint16_t));
        uint16_t *b = (uint16_t *)glorp_malloc((size_t)len * sizeof(uint16_t));
        gen_sparse_pair(a, b, len, alpha, 5 + sc, 0x100020003000ULL + (uint64_t)sc);

        HSResult hs = solve_hunt_szymanski(a, len, b, len, alpha, out_lcs, OUT_CAP);
        int32_t dp_len = verify_dp_lcs_len(a, len, b, len);
        if (!hs.valid || hs.lcs_len != dp_len) {
            return 0xDEAD1000ULL + (uint64_t)sc;
        }
        uint32_t eq_cnt = count_eq_mask_relaxed(a, b, len);

        h = glorp_fnv1a64_u64(h, (uint64_t)hs.lcs_len);
        h = glorp_fnv1a64_u64(h, (uint64_t)hs.total_matches);
        h = glorp_fnv1a64_u64(h, (uint64_t)hs.thresh_updates);
        h = glorp_fnv1a64_u64(h, hs.lcs_digest);
        h = glorp_fnv1a64_u64(h, (uint64_t)eq_cnt);
        glorp_free(b);
        glorp_free(a);
    }

    /* Phase 2: Long sparse-match diffing sequences (N = 3500..4096, large token alphabet) */
    const int32_t long_lens[3] = { 2400, 3200, 4096 };
    const int32_t alphas[3]    = { 512, 1024, 2048 };
    for (int32_t k = 0; k < 3; ++k) {
        int32_t len = long_lens[k];
        int32_t alpha = alphas[k];
        uint16_t *a = (uint16_t *)glorp_malloc((size_t)len * sizeof(uint16_t));
        uint16_t *b = (uint16_t *)glorp_malloc((size_t)len * sizeof(uint16_t));
        gen_sparse_pair(a, b, len, alpha, 7 + k * 2, 0x998877665544ULL + (uint64_t)k);

        HSResult hs = solve_hunt_szymanski(a, len, b, len, alpha, out_lcs, OUT_CAP);
        if (!hs.valid || hs.lcs_len <= 0) {
            return 0xDEAD2000ULL + (uint64_t)k;
        }
        uint32_t eq_cnt = count_eq_mask_relaxed(a, b, len);

        h = glorp_fnv1a64_u64(h, (uint64_t)hs.lcs_len);
        h = glorp_fnv1a64_u64(h, (uint64_t)hs.total_matches);
        h = glorp_fnv1a64_u64(h, (uint64_t)hs.thresh_updates);
        h = glorp_fnv1a64_u64(h, hs.lcs_digest);
        h = glorp_fnv1a64_u64(h, (uint64_t)eq_cnt);
        glorp_free(b);
        glorp_free(a);
    }

    glorp_free(out_lcs);
    return h;
}
