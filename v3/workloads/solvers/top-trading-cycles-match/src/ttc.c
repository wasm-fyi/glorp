#include "ttc.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static int32_t uf_find(int32_t *parent, int32_t x) {
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

static void uf_union(int32_t *parent, int32_t *sz, int32_t a, int32_t b) {
    int32_t ra = uf_find(parent, a);
    int32_t rb = uf_find(parent, b);
    if (ra == rb) return;
    if (sz[ra] < sz[rb]) {
        int32_t t = ra;
        ra = rb;
        rb = t;
    }
    parent[rb] = ra;
    sz[ra] += sz[rb];
}

typedef struct {
    int32_t n;
    int32_t *match;
    int32_t *item_taken;
    int32_t *pref_cursor;
    int32_t *point_to;
    int32_t *visit;
    int32_t *uf_parent;
    int32_t *uf_size;
    int32_t *row_buf;
    int32_t rounds;
    int32_t cycles_peeled;
    int32_t remaining;
    uint32_t stamp;
} housing_ctx_t;

/* Relaxed-SIMD vectorized scan to count remaining active agents */
static int32_t count_unmatched_simd(const int32_t *match, int32_t n) {
    v128_t neg1 = wasm_i32x4_splat(-1);
    v128_t one  = wasm_i32x4_splat(1);
    v128_t zero = wasm_i32x4_splat(0);
    v128_t acc  = zero;
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t m = wasm_v128_load(&match[i]);
        v128_t eq = wasm_i32x4_eq(m, neg1);
        v128_t sel = wasm_i32x4_relaxed_laneselect(one, zero, eq);
        acc = wasm_i32x4_add(acc, sel);
    }
    int32_t sum = wasm_i32x4_extract_lane(acc, 0) + wasm_i32x4_extract_lane(acc, 1) +
                  wasm_i32x4_extract_lane(acc, 2) + wasm_i32x4_extract_lane(acc, 3);
    for (; i < n; i++) {
        if (match[i] < 0) sum++;
    }
    return sum;
}

/* Tail-recursive Top Trading Cycles round peeling */
static int32_t housing_ttc_round(housing_ctx_t *ctx) {
    int32_t n = ctx->n;
    if (ctx->remaining <= 0) return ctx->rounds;

    /* Each unmatched agent points to their highest-ranked available house from Memory 1 */
    for (int32_t i = 0; i < n; i++) {
        if (ctx->match[i] >= 0) continue;
        ttc_mem_load(ctx->row_buf, (uint32_t)(i * TTC_MAX_AGENTS * (int32_t)sizeof(int32_t)),
                     (uint32_t)(n * (int32_t)sizeof(int32_t)));
        int32_t k = ctx->pref_cursor[i];
        while (k < n && ctx->item_taken[ctx->row_buf[k]]) {
            k++;
        }
        ctx->pref_cursor[i] = k;
        ctx->point_to[i] = ctx->row_buf[k];
    }

    /* Peel all directed cycles in the functional pointing graph */
    for (int32_t i = 0; i < n; i++) {
        if (ctx->match[i] >= 0 || ctx->visit[i] != 0) continue;
        ctx->stamp++;
        int32_t cur = i;
        while (cur >= 0 && ctx->match[cur] < 0 && ctx->visit[cur] == 0) {
            ctx->visit[cur] = (int32_t)ctx->stamp;
            cur = ctx->point_to[cur];
        }
        if (cur >= 0 && ctx->match[cur] < 0 && ctx->visit[cur] == (int32_t)ctx->stamp) {
            /* Found a directed cycle starting at cur */
            int32_t start = cur;
            int32_t u = start;
            do {
                int32_t nxt = ctx->point_to[u];
                ctx->match[u] = nxt;
                ctx->item_taken[nxt] = 1;
                ctx->remaining--;
                if (nxt != start) {
                    uf_union(ctx->uf_parent, ctx->uf_size, start, nxt);
                }
                u = nxt;
            } while (u != start);
            ctx->cycles_peeled++;
        }
    }

    /* Clear temporary non-matched visit markers for next round */
    for (int32_t i = 0; i < n; i++) {
        if (ctx->match[i] < 0) ctx->visit[i] = 0;
    }

    ctx->rounds++;
    if (count_unmatched_simd(ctx->match, n) == 0) {
        return ctx->rounds;
    }
    __attribute__((musttail)) return housing_ttc_round(ctx);
}

void ttc_solve_housing(int32_t n, uint64_t seed, ttc_housing_result_t *out) {
    int32_t *pref_matrix = (int32_t *)glorp_malloc((size_t)(n * TTC_MAX_AGENTS) * sizeof(int32_t));
    int32_t *rank_matrix = (int32_t *)glorp_malloc((size_t)(n * n) * sizeof(int32_t));
    int32_t *item_taken  = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *pref_cursor = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *point_to    = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *visit       = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *row_buf     = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    /* Generate correlated + idiosyncratic strict preference permutations */
    uint64_t rng = seed ^ 0xA5A55A5A13572468ULL;
    int32_t *pop_order = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t j = 0; j < n; j++) pop_order[j] = j;
    for (int32_t j = n - 1; j > 0; j--) {
        uint32_t k = (uint32_t)(glorp_splitmix64(&rng) % (uint64_t)(j + 1));
        int32_t tmp = pop_order[j];
        pop_order[j] = pop_order[k];
        pop_order[k] = tmp;
    }

    for (int32_t i = 0; i < n; i++) {
        int32_t *row = &pref_matrix[i * TTC_MAX_AGENTS];
        for (int32_t j = 0; j < n; j++) row[j] = pop_order[j];
        /* Local Fisher-Yates perturbation with spatial affinity */
        int32_t swaps = n / 2 + (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        for (int32_t s = 0; s < swaps; s++) {
            int32_t a = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
            int32_t b = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
            int32_t tmp = row[a];
            row[a] = row[b];
            row[b] = tmp;
        }
        for (int32_t r = 0; r < n; r++) {
            rank_matrix[i * n + row[r]] = r;
        }
    }

    /* Upload full preference matrix into Wasm 3.0 Memory 1 ($pref_mem) */
    ttc_mem_store(0, pref_matrix, (uint32_t)(n * TTC_MAX_AGENTS * (int32_t)sizeof(int32_t)));

    out->n_agents = n;
    for (int32_t i = 0; i < n; i++) {
        out->match[i] = -1;
        out->uf_parent[i] = i;
        out->uf_size[i] = 1;
    }

    housing_ctx_t ctx = {
        .n = n,
        .match = out->match,
        .item_taken = item_taken,
        .pref_cursor = pref_cursor,
        .point_to = point_to,
        .visit = visit,
        .uf_parent = out->uf_parent,
        .uf_size = out->uf_size,
        .row_buf = row_buf,
        .rounds = 0,
        .cycles_peeled = 0,
        .remaining = n,
        .stamp = 0
    };

    housing_ttc_round(&ctx);
    out->rounds = ctx.rounds;
    out->cycles_peeled = ctx.cycles_peeled;

    /* Verify bijection and strict core stability (envy-improving graph has no cycles) */
    uint8_t *seen_item = (uint8_t *)glorp_calloc((size_t)n, 1);
    uint64_t rank_sum = 0;
    for (int32_t i = 0; i < n; i++) {
        int32_t m = out->match[i];
        if (m < 0 || m >= n || seen_item[m]) __builtin_trap();
        seen_item[m] = 1;
        rank_sum += (uint64_t)(rank_matrix[i * n + m] + 1);
        /* Individual rationality: every agent gets something at least as good as initial house i */
        if (rank_matrix[i * n + m] > rank_matrix[i * n + i]) __builtin_trap();
    }
    out->total_rank_sum = rank_sum;

    /* Verify strict core stability via topological sort (Kahn's algorithm) on improving graph:
     * edge i -> j exists iff agent i strictly prefers house j over match[i].
     * Any blocking coalition would form a directed cycle in this graph! */
    int32_t *indeg = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *queue = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) {
        int32_t my_rank = rank_matrix[i * n + out->match[i]];
        for (int32_t r = 0; r < my_rank; r++) {
            int32_t j = pref_matrix[i * TTC_MAX_AGENTS + r];
            indeg[j]++;
        }
    }
    int32_t qh = 0, qt = 0;
    for (int32_t i = 0; i < n; i++) {
        if (indeg[i] == 0) queue[qt++] = i;
    }
    while (qh < qt) {
        int32_t i = queue[qh++];
        int32_t my_rank = rank_matrix[i * n + out->match[i]];
        for (int32_t r = 0; r < my_rank; r++) {
            int32_t j = pref_matrix[i * TTC_MAX_AGENTS + r];
            if (--indeg[j] == 0) queue[qt++] = j;
        }
    }
    if (qt != n) __builtin_trap();
}

/* Blood type compatibility: 0=O, 1=A, 2=B, 3=AB (donor -> recipient) */
static int blood_compat(int d, int r) {
    if (d == 0) return 1;
    if (d == 1) return (r == 1 || r == 3);
    if (d == 2) return (r == 2 || r == 3);
    return (r == 3);
}

void ttc_solve_kidney(int32_t n_pairs, int32_t n_altruistic, uint64_t seed, ttc_kidney_result_t *out) {
    int32_t total_donors = n_pairs + n_altruistic;
    uint64_t rng = seed ^ 0x9988776655443322ULL;

    int32_t *p_blood = (int32_t *)glorp_malloc((size_t)n_pairs * sizeof(int32_t));
    int32_t *d_blood = (int32_t *)glorp_malloc((size_t)total_donors * sizeof(int32_t));
    int32_t *compat_score = (int32_t *)glorp_calloc((size_t)(n_pairs * TTC_MAX_AGENTS), sizeof(int32_t));
    int32_t *pref_list = (int32_t *)glorp_malloc((size_t)(n_pairs * TTC_MAX_AGENTS) * sizeof(int32_t));
    int32_t *pref_len  = (int32_t *)glorp_calloc((size_t)n_pairs, sizeof(int32_t));

    /* Sample blood types (O:45%, A:40%, B:11%, AB:4%) */
    for (int32_t i = 0; i < n_pairs; i++) {
        uint64_t r = glorp_splitmix64(&rng) % 100;
        p_blood[i] = (r < 45) ? 0 : (r < 85) ? 1 : (r < 96) ? 2 : 3;
        r = glorp_splitmix64(&rng) % 100;
        d_blood[i] = (r < 45) ? 0 : (r < 85) ? 1 : (r < 96) ? 2 : 3;
    }
    for (int32_t a = 0; a < n_altruistic; a++) {
        uint64_t r = glorp_splitmix64(&rng) % 100;
        d_blood[n_pairs + a] = (r < 60) ? 0 : (r < 88) ? 1 : 2;
    }

    /* Build compatibility matrix & sorted preference list per patient */
    for (int32_t i = 0; i < n_pairs; i++) {
        int32_t pra_pct = (int32_t)(glorp_splitmix64(&rng) % 65); /* sensitization */
        int32_t cnt = 0;
        for (int32_t d = 0; d < total_donors; d++) {
            if (d == i) continue; /* incompatible with own donor */
            if (!blood_compat(d_blood[d], p_blood[i])) continue;
            if ((int32_t)(glorp_splitmix64(&rng) % 100) < pra_pct) continue;
            int32_t score = 100 + (int32_t)(glorp_splitmix64(&rng) % 900);
            compat_score[i * TTC_MAX_AGENTS + d] = score;
            pref_list[i * TTC_MAX_AGENTS + cnt++] = d;
        }
        pref_len[i] = cnt;
        /* Insertion sort descending by score */
        int32_t *row = &pref_list[i * TTC_MAX_AGENTS];
        for (int32_t a = 1; a < cnt; a++) {
            int32_t key = row[a];
            int32_t ks = compat_score[i * TTC_MAX_AGENTS + key];
            int32_t b = a - 1;
            while (b >= 0 && (compat_score[i * TTC_MAX_AGENTS + row[b]] < ks ||
                              (compat_score[i * TTC_MAX_AGENTS + row[b]] == ks && row[b] > key))) {
                row[b + 1] = row[b];
                b--;
            }
            row[b + 1] = key;
        }
    }

    /* Store compatibility matrix in Memory 1 at offset 0x20000 */
    ttc_mem_store(0x20000u, compat_score, (uint32_t)(n_pairs * TTC_MAX_AGENTS * (int32_t)sizeof(int32_t)));

    int32_t *donor_used = (int32_t *)glorp_calloc((size_t)total_donors, sizeof(int32_t));
    int32_t *pair_done  = (int32_t *)glorp_calloc((size_t)n_pairs, sizeof(int32_t));
    int32_t *point_to   = (int32_t *)glorp_malloc((size_t)n_pairs * sizeof(int32_t));
    int32_t *visit      = (int32_t *)glorp_calloc((size_t)n_pairs, sizeof(int32_t));
    int32_t *score_row  = (int32_t *)glorp_malloc((size_t)TTC_MAX_AGENTS * sizeof(int32_t));

    for (int32_t i = 0; i < n_pairs; i++) out->match[i] = -1;
    out->n_pairs = n_pairs;
    out->n_altruistic = n_altruistic;
    out->rounds = 0;
    out->cycles_peeled = 0;
    out->chains_peeled = 0;
    out->matched_count = 0;
    out->total_score = 0;

    uint32_t stamp = 0;
    for (;;) {
        int32_t any_active = 0;
        for (int32_t i = 0; i < n_pairs; i++) {
            if (pair_done[i]) {
                point_to[i] = -2;
                continue;
            }
            int32_t best_d = -1;
            int32_t len = pref_len[i];
            const int32_t *row = &pref_list[i * TTC_MAX_AGENTS];
            for (int32_t k = 0; k < len; k++) {
                int32_t d = row[k];
                if (!donor_used[d]) {
                    best_d = d;
                    break;
                }
            }
            point_to[i] = best_d;
            if (best_d >= 0) any_active = 1;
        }
        if (!any_active) break;
        out->rounds++;

        /* Step 1: Peel all directed cycles among patient-donor pairs */
        int32_t peeled_cycle = 0;
        for (int32_t i = 0; i < n_pairs; i++) {
            if (pair_done[i] || point_to[i] < 0 || point_to[i] >= n_pairs || visit[i] != 0) continue;
            stamp++;
            int32_t cur = i;
            while (cur >= 0 && cur < n_pairs && !pair_done[cur] && visit[cur] == 0) {
                visit[cur] = (int32_t)stamp;
                cur = point_to[cur];
            }
            if (cur >= 0 && cur < n_pairs && !pair_done[cur] && visit[cur] == (int32_t)stamp) {
                int32_t start = cur;
                int32_t u = start;
                do {
                    int32_t d = point_to[u];
                    ttc_mem_load(score_row, 0x20000u + (uint32_t)(u * TTC_MAX_AGENTS * (int32_t)sizeof(int32_t)),
                                 (uint32_t)(total_donors * (int32_t)sizeof(int32_t)));
                    out->match[u] = d;
                    out->matched_count++;
                    out->total_score += (uint64_t)score_row[d];
                    pair_done[u] = 1;
                    donor_used[d] = 1;
                    u = d;
                } while (u != start);
                out->cycles_peeled++;
                peeled_cycle = 1;
            }
        }
        for (int32_t i = 0; i < n_pairs; i++) visit[i] = 0;
        if (peeled_cycle) continue;

        /* Step 2: No cycle exists -> peel a W-chain terminating at an unused altruistic donor */
        int32_t best_chain_head = -1;
        int32_t best_chain_len = 0;
        for (int32_t i = 0; i < n_pairs; i++) {
            if (pair_done[i] || point_to[i] < 0) continue;
            int32_t cur = i;
            int32_t clen = 0;
            while (cur >= 0 && cur < n_pairs && clen <= n_pairs) {
                clen++;
                cur = point_to[cur];
            }
            if (cur >= n_pairs && !donor_used[cur] && clen > best_chain_len) {
                best_chain_len = clen;
                best_chain_head = i;
            }
        }
        if (best_chain_head < 0) break;

        /* Execute the chosen chain: head receives its pointed donor, freeing its own donor, etc. */
        int32_t u = best_chain_head;
        while (u >= 0 && u < n_pairs) {
            int32_t d = point_to[u];
            ttc_mem_load(score_row, 0x20000u + (uint32_t)(u * TTC_MAX_AGENTS * (int32_t)sizeof(int32_t)),
                         (uint32_t)(total_donors * (int32_t)sizeof(int32_t)));
            out->match[u] = d;
            out->matched_count++;
            out->total_score += (uint64_t)score_row[d];
            pair_done[u] = 1;
            donor_used[d] = 1;
            u = d;
        }
        out->chains_peeled++;
    }

    /* Verify compatibility and uniqueness of all matched donors */
    uint8_t *used_check = (uint8_t *)glorp_calloc((size_t)total_donors, 1);
    for (int32_t i = 0; i < n_pairs; i++) {
        int32_t d = out->match[i];
        if (d >= 0) {
            if (d >= total_donors || used_check[d]) __builtin_trap();
            if (compat_score[i * TTC_MAX_AGENTS + d] <= 0) __builtin_trap();
            used_check[d] = 1;
        }
    }
}
