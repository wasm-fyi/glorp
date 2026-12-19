#include "lsh.hpp"
#include "glorp_shim.h"

#include <string.h>

namespace glorp_lsh {

static inline uint32_t mix_bucket(uint32_t code0, uint32_t code1, uint32_t *out_full_key) {
    uint32_t full = (code0 << 12) ^ code1;
    *out_full_key = full;
    uint32_t h = full * 2654435761u;
    h ^= h >> 16;
    return h & (uint32_t)(NUM_BUCKETS - 1);
}

void CrossPolytopeIndex::init(const float *vectors, uint32_t num_vecs, uint64_t seed) {
    vecs_ = vectors;
    num_vecs_ = num_vecs;
    visited_epoch_ = (uint32_t *)glorp_calloc(num_vecs, sizeof(uint32_t));
    cur_epoch_ = 1;

    uint64_t rng = seed;
    float rot_buf[DIM];
    AxisCandidate cand[2];

    for (int t = 0; t < NUM_TABLES; t++) {
        HashTable &tbl = tables_[t];
        tbl.head = (uint32_t *)glorp_malloc((size_t)NUM_BUCKETS * sizeof(uint32_t));
        tbl.next = (uint32_t *)glorp_malloc((size_t)num_vecs * sizeof(uint32_t));
        tbl.bucket_id = (uint32_t *)glorp_malloc((size_t)num_vecs * sizeof(uint32_t));
        for (int b = 0; b < NUM_BUCKETS; b++) {
            tbl.head[b] = 0xFFFFFFFFu;
        }
        for (int m = 0; m < HASH_CONCAT * FWHT_ROUNDS * DIM; m++) {
            uint64_t r = glorp_splitmix64(&rng);
            tbl.sign_masks[m] = (r & 1ULL) ? 0x80000000u : 0x00000000u;
        }

        for (uint32_t vid = 0; vid < num_vecs; vid++) {
            const float *v = vecs_ + (size_t)vid * (size_t)DIM;
            uint32_t codes[HASH_CONCAT];
            for (int c = 0; c < HASH_CONCAT; c++) {
                fwht_3round_rotate(v, rot_buf, tbl.sign_masks + c * FWHT_ROUNDS * DIM, DIM);
                extract_cp_probes(rot_buf, DIM, cand, 1);
                codes[c] = cand[0].code;
            }
            uint32_t full_key = 0;
            uint32_t bkt = mix_bucket(codes[0], codes[1], &full_key);
            tbl.bucket_id[vid] = full_key;
            tbl.next[vid] = tbl.head[bkt];
            tbl.head[bkt] = vid;
        }
    }
}

uint32_t CrossPolytopeIndex::query_knn(const float *qvec,
                                       uint32_t k,
                                       uint32_t probes_per_table,
                                       Neighbor *out_neighbors) {
    if (cur_epoch_ >= 0xFFFFFFFEu) {
        memset(visited_epoch_, 0, (size_t)num_vecs_ * sizeof(uint32_t));
        cur_epoch_ = 1;
    }
    uint32_t epoch = cur_epoch_++;

    uint32_t best_len = 0;
    uint32_t total_candidates = 0;
    float rot_buf[DIM];
    enum { MAX_PROBE_AXES = 6 };
    AxisCandidate cands0[MAX_PROBE_AXES];
    AxisCandidate cands1[MAX_PROBE_AXES];

    struct ProbePair {
        uint16_t i0;
        uint16_t i1;
        float score;
    };
    ProbePair pairs[MAX_PROBE_AXES * MAX_PROBE_AXES];

    for (int t = 0; t < NUM_TABLES; t++) {
        const HashTable &tbl = tables_[t];
        fwht_3round_rotate(qvec, rot_buf, tbl.sign_masks, DIM);
        extract_cp_probes(rot_buf, DIM, cands0, MAX_PROBE_AXES);
        fwht_3round_rotate(qvec, rot_buf, tbl.sign_masks + FWHT_ROUNDS * DIM, DIM);
        extract_cp_probes(rot_buf, DIM, cands1, MAX_PROBE_AXES);

        // Build and partially select top probes_per_table (i0, i1) pairs by additive score
        int npairs = 0;
        for (int a = 0; a < MAX_PROBE_AXES; a++) {
            for (int b = 0; b < MAX_PROBE_AXES; b++) {
                pairs[npairs++] = { (uint16_t)a, (uint16_t)b, cands0[a].score + cands1[b].score };
            }
        }
        uint32_t limit = probes_per_table < (uint32_t)npairs ? probes_per_table : (uint32_t)npairs;
        for (uint32_t p = 0; p < limit; p++) {
            uint32_t best_idx = p;
            for (int j = (int)p + 1; j < npairs; j++) {
                if (pairs[j].score < pairs[best_idx].score) best_idx = (uint32_t)j;
            }
            if (best_idx != p) {
                ProbePair tmp = pairs[p];
                pairs[p] = pairs[best_idx];
                pairs[best_idx] = tmp;
            }

            uint32_t c0 = cands0[pairs[p].i0].code;
            uint32_t c1 = cands1[pairs[p].i1].code;
            uint32_t full_key = 0;
            uint32_t bkt = mix_bucket(c0, c1, &full_key);

            for (uint32_t cur = tbl.head[bkt]; cur != 0xFFFFFFFFu; cur = tbl.next[cur]) {
                if (tbl.bucket_id[cur] != full_key) continue;
                if (visited_epoch_[cur] == epoch) continue;
                visited_epoch_[cur] = epoch;
                total_candidates++;

                float sim = dot_product_relaxed_simd(qvec, vecs_ + (size_t)cur * (size_t)DIM, DIM);
                if (best_len < k) {
                    uint32_t pos = best_len++;
                    while (pos > 0 && out_neighbors[pos - 1].cosine < sim) {
                        out_neighbors[pos] = out_neighbors[pos - 1];
                        pos--;
                    }
                    out_neighbors[pos] = { cur, sim };
                } else if (sim > out_neighbors[k - 1].cosine) {
                    uint32_t pos = k - 1;
                    while (pos > 0 && out_neighbors[pos - 1].cosine < sim) {
                        out_neighbors[pos] = out_neighbors[pos - 1];
                        pos--;
                    }
                    out_neighbors[pos] = { cur, sim };
                }
            }
        }
    }
    return total_candidates;
}

} // namespace glorp_lsh
