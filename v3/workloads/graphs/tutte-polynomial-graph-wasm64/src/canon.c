#include "tutte.h"
#include "xxhash.h"

/* Weisfeiler-Lehman 2-round vertex refinement + backtracking canonical upper-triangle pack */
static void compute_wl_colors(const MultiGraph *g, uint64_t colors[MAX_TUTTE_N]) {
    uint32_t n = g->n;
    uint64_t next_c[MAX_TUTTE_N];

    for (uint32_t u = 0; u < n; u++) {
        uint64_t deg = 0;
        uint64_t max_mult = 0;
        for (uint32_t v = 0; v < n; v++) {
            uint64_t m = g->adj[u][v];
            deg += m;
            if (m > max_mult) max_mult = m;
        }
        colors[u] = (deg << 16) ^ (max_mult << 8) ^ (uint64_t)g->adj[u][u];
    }

    for (int round = 0; round < 2; round++) {
        for (uint32_t u = 0; u < n; u++) {
            uint64_t nb_sigs[MAX_TUTTE_N];
            uint32_t cnt = 0;
            for (uint32_t v = 0; v < n; v++) {
                if (u != v && g->adj[u][v] > 0) {
                    nb_sigs[cnt++] = (colors[v] * 0x9E3779B97F4A7C15ULL) ^ ((uint64_t)g->adj[u][v] << 48);
                }
            }
            /* Insertion sort neighbor signatures for permutation invariance */
            for (uint32_t i = 1; i < cnt; i++) {
                uint64_t key = nb_sigs[i];
                uint32_t j = i;
                while (j > 0 && nb_sigs[j - 1] > key) {
                    nb_sigs[j] = nb_sigs[j - 1];
                    j--;
                }
                nb_sigs[j] = key;
            }
            uint64_t h = XXH64(nb_sigs, cnt * sizeof(uint64_t), colors[u] ^ (uint64_t)(round + 1));
            next_c[u] = h;
        }
        for (uint32_t u = 0; u < n; u++) colors[u] = next_c[u];
    }
}

typedef struct {
    const MultiGraph *g;
    uint32_t n;
    uint32_t class_count;
    uint32_t class_verts[MAX_TUTTE_N][MAX_TUTTE_N];
    uint32_t class_sizes[MAX_TUTTE_N];
    uint8_t cur_perm[MAX_TUTTE_N];
    uint8_t best_packed[120];
    uint8_t len;
    bool has_best;
} CanonSearch;

static void canon_dfs(CanonSearch *cs, uint32_t class_idx, uint32_t pos_in_class, uint32_t out_idx, uint32_t used_mask) {
    if (class_idx == cs->class_count) {
        uint8_t cand[120];
        uint32_t k = 0;
        for (uint32_t i = 0; i < cs->n; i++) {
            uint8_t u = cs->cur_perm[i];
            for (uint32_t j = i + 1; j < cs->n; j++) {
                cand[k++] = cs->g->adj[u][cs->cur_perm[j]];
            }
        }
        if (!cs->has_best) {
            for (uint32_t i = 0; i < k; i++) cs->best_packed[i] = cand[i];
            cs->has_best = true;
        } else {
            for (uint32_t i = 0; i < k; i++) {
                if (cand[i] < cs->best_packed[i]) {
                    for (uint32_t t = 0; t < k; t++) cs->best_packed[t] = cand[t];
                    break;
                }
                if (cand[i] > cs->best_packed[i]) break;
            }
        }
        return;
    }

    uint32_t sz = cs->class_sizes[class_idx];
    if (pos_in_class == sz) {
        canon_dfs(cs, class_idx + 1, 0, out_idx, used_mask);
        return;
    }

    /* Limit symmetry branching when an automorphism class is large to stay fast */
    uint32_t tried = 0;
    for (uint32_t idx = 0; idx < sz; idx++) {
        uint32_t v = cs->class_verts[class_idx][idx];
        if (used_mask & (1u << v)) continue;
        cs->cur_perm[out_idx] = (uint8_t)v;
        canon_dfs(cs, class_idx, pos_in_class + 1, out_idx + 1, used_mask | (1u << v));
        tried++;
        if (sz > 5 && tried >= 2) break;
    }
}

void mg_canonicalize(const MultiGraph *g, CanonKey *out_key) {
    uint32_t n = g->n;
    out_key->n = (uint8_t)n;
    out_key->len = (uint8_t)((n * (n - 1u)) / 2u);

    uint64_t colors[MAX_TUTTE_N];
    compute_wl_colors(g, colors);

    uint32_t order[MAX_TUTTE_N];
    for (uint32_t i = 0; i < n; i++) order[i] = i;
    for (uint32_t i = 1; i < n; i++) {
        uint32_t v = order[i];
        uint32_t j = i;
        while (j > 0 && colors[order[j - 1]] > colors[v]) {
            order[j] = order[j - 1];
            j--;
        }
        order[j] = v;
    }

    CanonSearch cs;
    cs.g = g;
    cs.n = n;
    cs.class_count = 0;
    cs.len = out_key->len;
    cs.has_best = false;

    uint32_t i = 0;
    while (i < n) {
        uint64_t c = colors[order[i]];
        uint32_t j = i;
        uint32_t cnt = 0;
        while (j < n && colors[order[j]] == c) {
            cs.class_verts[cs.class_count][cnt++] = order[j];
            j++;
        }
        cs.class_sizes[cs.class_count] = cnt;
        cs.class_count++;
        i = j;
    }

    canon_dfs(&cs, 0, 0, 0, 0);
    for (uint32_t k = 0; k < out_key->len; k++) {
        out_key->packed[k] = cs.best_packed[k];
    }
    for (uint32_t k = out_key->len; k < 120; k++) {
        out_key->packed[k] = 0;
    }
    out_key->hash = XXH64(out_key->packed, out_key->len, ((uint64_t)n << 32) ^ 0x5455545445ULL);
}
