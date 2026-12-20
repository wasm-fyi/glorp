#include "lsh.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

namespace {

struct BandBucketEntry {
    uint64_t key;
    uint32_t doc_id;
};

static void sort_bucket_entries(BandBucketEntry *arr, uint32_t n) {
    for (uint32_t gap = n / 2; gap > 0; gap /= 2) {
        for (uint32_t i = gap; i < n; i++) {
            BandBucketEntry tmp = arr[i];
            uint32_t j = i;
            while (j >= gap && (arr[j - gap].key > tmp.key ||
                   (arr[j - gap].key == tmp.key && arr[j - gap].doc_id > tmp.doc_id))) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

struct UnionFind {
    uint32_t parent[NUM_DOCS];
    uint32_t rank[NUM_DOCS];

    void init() {
        for (uint32_t i = 0; i < NUM_DOCS; i++) {
            parent[i] = i;
            rank[i] = 0;
        }
    }

    uint32_t find(uint32_t x) {
        while (parent[x] != x) {
            parent[x] = parent[parent[x]];
            x = parent[x];
        }
        return x;
    }

    void unite(uint32_t a, uint32_t b) {
        a = find(a);
        b = find(b);
        if (a == b) return;
        if (rank[a] < rank[b]) {
            uint32_t t = a; a = b; b = t;
        }
        parent[b] = a;
        if (rank[a] == rank[b]) rank[a]++;
    }
};

} // namespace

LshStats run_lsh_clustering(const MinHashCorpus *corpus, double threshold) {
    /* Bitset of candidate pairs (NUM_DOCS * NUM_DOCS / 8 = 8 KB) */
    constexpr uint32_t BITSET_WORDS = (NUM_DOCS * NUM_DOCS) / 64u;
    uint64_t *cand_bits = (uint64_t *)glorp_calloc(BITSET_WORDS, sizeof(uint64_t));

    BandBucketEntry entries[NUM_DOCS];
    uint32_t candidate_pairs = 0;

    for (uint32_t b = 0; b < LSH_BANDS; b++) {
        for (uint32_t d = 0; d < NUM_DOCS; d++) {
            entries[d].key = XXH64(&corpus->sigs[d][b * LSH_ROWS],
                                   LSH_ROWS * sizeof(uint32_t),
                                   0x4C534800ULL + b);
            entries[d].doc_id = d;
        }
        sort_bucket_entries(entries, NUM_DOCS);

        uint32_t i = 0;
        while (i < NUM_DOCS) {
            uint32_t j = i + 1;
            while (j < NUM_DOCS && entries[j].key == entries[i].key) {
                j++;
            }
            if (j - i > 1) {
                for (uint32_t p = i; p < j; p++) {
                    for (uint32_t q = p + 1; q < j; q++) {
                        uint32_t u = entries[p].doc_id;
                        uint32_t v = entries[q].doc_id;
                        if (u > v) { uint32_t t = u; u = v; v = t; }
                        uint32_t bit_idx = u * NUM_DOCS + v;
                        uint64_t mask = 1ULL << (bit_idx & 63u);
                        if ((cand_bits[bit_idx >> 6] & mask) == 0) {
                            cand_bits[bit_idx >> 6] |= mask;
                            candidate_pairs++;
                        }
                    }
                }
            }
            i = j;
        }
    }

    UnionFind uf;
    uf.init();

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, candidate_pairs);

    uint32_t verified_pairs = 0;
    for (uint32_t u = 0; u < NUM_DOCS; u++) {
        for (uint32_t v = u + 1; v < NUM_DOCS; v++) {
            uint32_t bit_idx = u * NUM_DOCS + v;
            if ((cand_bits[bit_idx >> 6] & (1ULL << (bit_idx & 63u))) == 0) continue;

            double est = estimated_jaccard(corpus->sigs[u], corpus->sigs[v]);
            double ex = exact_jaccard(corpus->docs[u], corpus->docs[v]);
            if (est >= threshold && ex >= threshold) {
                verified_pairs++;
                uf.unite(u, v);
                uint64_t est_q = (uint64_t)(est * 10000.0 + 0.5);
                uint64_t ex_q = (uint64_t)(ex * 10000.0 + 0.5);
                h = glorp_fnv1a64_u64(h, ((uint64_t)u << 32) | v);
                h = glorp_fnv1a64_u64(h, (est_q << 16) | ex_q);
            }
        }
    }

    uint32_t cluster_count = 0;
    for (uint32_t d = 0; d < NUM_DOCS; d++) {
        uint32_t root = uf.find(d);
        if (root == d) cluster_count++;
        h = glorp_fnv1a64_u64(h, ((uint64_t)d << 16) | root);
    }

    glorp_free(cand_bits);

    LshStats stats;
    stats.candidate_pairs = candidate_pairs;
    stats.verified_pairs = verified_pairs;
    stats.cluster_count = cluster_count;
    stats.checksum = h;
    return stats;
}
