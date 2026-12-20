#include "lpa.h"
#include "glorp_shim.h"

#define HT_SIZE 512u
#define HT_MASK (HT_SIZE - 1u)

typedef struct {
    uint32_t key;
    uint64_t weight;
    uint32_t stamp;
} LabelSlot;

static inline uint32_t hash_lbl(uint32_t k) {
    k ^= k >> 16;
    k *= 0x85ebca6bu;
    k ^= k >> 13;
    return k;
}

static double compute_modularity(const WeightedGraph *g, const uint32_t *labels, uint32_t num_comms) {
    if (g->total_weight_2m == 0) return 0.0;
    double two_m = (double)g->total_weight_2m;
    uint64_t *comm_deg = (uint64_t *)glorp_calloc(num_comms, sizeof(uint64_t));
    uint64_t *comm_in = (uint64_t *)glorp_calloc(num_comms, sizeof(uint64_t));

    for (uint32_t u = 0; u < g->n; u++) {
        uint32_t cu = labels[u];
        comm_deg[cu] += g->strength[u];
        for (uint32_t e = g->row_ptr[u]; e < g->row_ptr[u + 1]; e++) {
            uint32_t v = g->col_idx[e];
            if (labels[v] == cu) {
                comm_in[cu] += g->edge_w[e];
            }
        }
    }

    double q = 0.0;
    for (uint32_t c = 0; c < num_comms; c++) {
        double ac = (double)comm_deg[c] / two_m;
        double ecc = (double)comm_in[c] / two_m;
        q += ecc - ac * ac;
    }
    return q;
}

LpaResult run_cordasco_gargano_lpa(const WeightedGraph *g, uint32_t max_iters, uint64_t seed) {
    uint32_t n = g->n;
    uint64_t rng = seed;

    uint32_t *labels = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint32_t *active = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint32_t *next_active = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint8_t *in_next = (uint8_t *)glorp_calloc(n, sizeof(uint8_t));
    LabelSlot *ht = (LabelSlot *)glorp_calloc(HT_SIZE, sizeof(LabelSlot));

    uint32_t active_cnt = n;
    for (uint32_t i = 0; i < n; i++) {
        labels[i] = i;
        active[i] = i;
    }

    uint32_t stamp = 1;
    uint32_t iters = 0;
    uint32_t total_updates = 0;

    for (uint32_t it = 1; it <= max_iters && active_cnt > 0; it++) {
        iters = it;

        // Fisher-Yates shuffle of active node queue
        for (uint32_t i = active_cnt - 1; i > 0; i--) {
            uint32_t j = (uint32_t)(glorp_splitmix64(&rng) % (uint64_t)(i + 1));
            uint32_t tmp = active[i];
            active[i] = active[j];
            active[j] = tmp;
        }

        uint32_t next_cnt = 0;
        for (uint32_t idx = 0; idx < active_cnt; idx++) {
            uint32_t u = active[idx];
            uint32_t start = g->row_ptr[u];
            uint32_t end = g->row_ptr[u + 1];
            if (start == end) continue;

            stamp++;
            uint32_t cur_lbl = labels[u];
            uint64_t cur_lbl_w = 0;
            uint64_t best_w = 0;
            uint32_t best_lbl = cur_lbl;
            uint32_t tie_count = 0;

            for (uint32_t e = start; e < end; e++) {
                uint32_t v = g->col_idx[e];
                uint32_t lbl = labels[v];
                uint64_t w = g->edge_w[e];

                uint32_t slot = hash_lbl(lbl) & HT_MASK;
                while (ht[slot].stamp == stamp && ht[slot].key != lbl) {
                    slot = (slot + 1u) & HT_MASK;
                }
                if (ht[slot].stamp != stamp) {
                    ht[slot].stamp = stamp;
                    ht[slot].key = lbl;
                    ht[slot].weight = w;
                } else {
                    ht[slot].weight += w;
                }

                uint64_t total_w = ht[slot].weight;
                if (lbl == cur_lbl) {
                    cur_lbl_w = total_w;
                }
                if (total_w > best_w) {
                    best_w = total_w;
                    best_lbl = lbl;
                    tie_count = 1;
                } else if (total_w == best_w && lbl != best_lbl) {
                    tie_count++;
                    // Reservoir deterministic tie-break
                    if ((glorp_splitmix64(&rng) % tie_count) == 0) {
                        best_lbl = lbl;
                    }
                }
            }

            // Cordasco-Gargano stability rule: retain current label on tie with max weight
            if (cur_lbl_w == best_w) {
                best_lbl = cur_lbl;
            }

            if (best_lbl != cur_lbl) {
                labels[u] = best_lbl;
                total_updates++;
                for (uint32_t e = start; e < end; e++) {
                    uint32_t v = g->col_idx[e];
                    if (labels[v] != best_lbl && !in_next[v]) {
                        in_next[v] = 1;
                        next_active[next_cnt++] = v;
                    }
                }
            }
        }

        for (uint32_t i = 0; i < next_cnt; i++) {
            uint32_t v = next_active[i];
            active[i] = v;
            in_next[v] = 0;
        }
        active_cnt = next_cnt;
    }

    // Canonicalize community labels in order of first node appearance
    int32_t *remap = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    for (uint32_t i = 0; i < n; i++) remap[i] = -1;
    uint32_t num_comms = 0;
    for (uint32_t i = 0; i < n; i++) {
        uint32_t l = labels[i];
        if (remap[l] < 0) {
            remap[l] = (int32_t)(num_comms++);
        }
        labels[i] = (uint32_t)remap[l];
    }

    double mod = compute_modularity(g, labels, num_comms);

    LpaResult res;
    res.labels = labels;
    res.num_communities = num_comms;
    res.iterations = iters;
    res.total_updates = total_updates;
    res.modularity = mod;
    return res;
}
