#include "minhash.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace {

static void sort_u64(uint64_t *arr, uint32_t n) {
    if (n <= 1) return;
    /* Simple bottom-up merge or Shell sort for small shingle sets */
    for (uint32_t gap = n / 2; gap > 0; gap /= 2) {
        for (uint32_t i = gap; i < n; i++) {
            uint64_t tmp = arr[i];
            uint32_t j = i;
            while (j >= gap && arr[j - gap] > tmp) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

static uint32_t dedup_u64(uint64_t *arr, uint32_t n) {
    if (n == 0) return 0;
    sort_u64(arr, n);
    uint32_t w = 1;
    for (uint32_t i = 1; i < n; i++) {
        if (arr[i] != arr[w - 1]) arr[w++] = arr[i];
    }
    return w;
}

} // namespace

void build_minhash_corpus(MinHashCorpus *corpus) {
    uint64_t rng = 0x4D494E4841534831ULL;

    for (uint32_t p = 0; p < NUM_PERM; p++) {
        corpus->perm_a[p] = glorp_splitmix64(&rng) | 1ULL;
        corpus->perm_b[p] = glorp_splitmix64(&rng);
    }

    constexpr uint32_t MAX_TOKS = 96;
    uint32_t base_tokens[32][MAX_TOKS];
    uint32_t base_lens[32];

    for (uint32_t f = 0; f < 32; f++) {
        base_lens[f] = 64 + (uint32_t)(glorp_splitmix64(&rng) % 20u);
        for (uint32_t i = 0; i < base_lens[f]; i++) {
            base_tokens[f][i] = (uint32_t)(glorp_splitmix64(&rng) % 2048u) + 100u;
        }
    }

    uint32_t doc_toks[MAX_TOKS];
    uint64_t tmp_shingles[MAX_TOKS];

    for (uint32_t d = 0; d < NUM_DOCS; d++) {
        uint32_t n_toks = 0;
        if (d < 192) {
            /* 32 near-duplicate clusters x 6 variants */
            uint32_t fam = d / 6u;
            uint32_t var = d % 6u;
            n_toks = base_lens[fam];
            for (uint32_t i = 0; i < n_toks; i++) {
                doc_toks[i] = base_tokens[fam][i];
            }
            /* Mutate a few positions deterministically */
            uint32_t edits = var * 2u;
            for (uint32_t e = 0; e < edits; e++) {
                uint32_t pos = (uint32_t)(glorp_splitmix64(&rng) % n_toks);
                doc_toks[pos] = 5000u + (uint32_t)(glorp_splitmix64(&rng) % 1000u);
            }
        } else {
            /* 64 unrelated background documents */
            n_toks = 64 + (uint32_t)(glorp_splitmix64(&rng) % 24u);
            for (uint32_t i = 0; i < n_toks; i++) {
                doc_toks[i] = 10000u + (uint32_t)(glorp_splitmix64(&rng) % 4096u);
            }
        }

        /* Extract 3-token shingles hashed with XXH64 */
        uint32_t n_sh = (n_toks >= 3) ? (n_toks - 2u) : 0u;
        for (uint32_t i = 0; i < n_sh; i++) {
            tmp_shingles[i] = XXH64(&doc_toks[i], 3u * sizeof(uint32_t), 0x5348494EULL);
        }
        uint32_t uniq = dedup_u64(tmp_shingles, n_sh);

        corpus->docs[d].len = uniq;
        corpus->docs[d].items = (uint64_t *)glorp_malloc(uniq * sizeof(uint64_t));
        for (uint32_t i = 0; i < uniq; i++) {
            corpus->docs[d].items[i] = tmp_shingles[i];
        }

        /* Compute 128 MinHash signatures */
        for (uint32_t p = 0; p < NUM_PERM; p++) {
            uint32_t min_val = 0xFFFFFFFFu;
            uint64_t a = corpus->perm_a[p];
            uint64_t b = corpus->perm_b[p];
            for (uint32_t i = 0; i < uniq; i++) {
                uint64_t mixed = (a * corpus->docs[d].items[i] + b);
                uint32_t hv = (uint32_t)(mixed >> 32) ^ (uint32_t)mixed;
                if (hv < min_val) min_val = hv;
            }
            corpus->sigs[d][p] = min_val;
        }
    }
}

double exact_jaccard(const ShingleSet &a, const ShingleSet &b) {
    uint32_t i = 0, j = 0, inter = 0;
    while (i < a.len && j < b.len) {
        if (a.items[i] == b.items[j]) {
            inter++;
            i++;
            j++;
        } else if (a.items[i] < b.items[j]) {
            i++;
        } else {
            j++;
        }
    }
    uint32_t uni = a.len + b.len - inter;
    return uni ? (double)inter / (double)uni : 0.0;
}

double estimated_jaccard(const uint32_t *sig_a, const uint32_t *sig_b) {
    uint32_t eq = 0;
    for (uint32_t p = 0; p < NUM_PERM; p++) {
        if (sig_a[p] == sig_b[p]) eq++;
    }
    return (double)eq / (double)NUM_PERM;
}
