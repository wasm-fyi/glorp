#include "teaser.hpp"
#include "glorp_shim.h"
#include <stdlib.h>

namespace teaser {

struct IntervalEvt {
    double val;
    int32_t delta;
};

static int cmp_evt(const void *a, const void *b) {
    const IntervalEvt *ea = (const IntervalEvt *)a;
    const IntervalEvt *eb = (const IntervalEvt *)b;
    if (ea->val < eb->val) return -1;
    if (ea->val > eb->val) return 1;
    return eb->delta - ea->delta; /* +1 before -1 on ties */
}

double adaptive_voting_1d(const double *centers, const double *radii, int32_t m) {
    if (m <= 0) return 0.0;
    IntervalEvt *evts = (IntervalEvt *)glorp_malloc((size_t)(2 * m) * sizeof(IntervalEvt));
    for (int32_t i = 0; i < m; i++) {
        evts[2 * i + 0] = {centers[i] - radii[i], +1};
        evts[2 * i + 1] = {centers[i] + radii[i], -1};
    }
    qsort(evts, (size_t)(2 * m), sizeof(IntervalEvt), cmp_evt);

    int32_t cur = 0, best_cnt = -1;
    double best_mid = centers[0];
    for (int32_t i = 0; i < 2 * m - 1; i++) {
        cur += evts[i].delta;
        if (cur > best_cnt) {
            best_cnt = cur;
            best_mid = 0.5 * (evts[i].val + evts[i + 1].val);
        }
    }

    /* Refine with inlier weighted mean inside winning consensus interval */
    double num = 0.0, den = 0.0;
    for (int32_t i = 0; i < m; i++) {
        if (fabs(centers[i] - best_mid) <= radii[i]) {
            double w = 1.0 / (radii[i] * radii[i] + 1e-6);
            num += w * centers[i];
            den += w;
        }
    }
    glorp_free(evts);
    return (den > 0.0) ? (num / den) : best_mid;
}

/* Stage 1: Scale Estimation via TRIMs + 1D Adaptive Voting */
double estimate_scale_adaptive_voting(const PcrProblem &prob) {
    const int32_t n = prob.n;
    /* Sample deterministic pairs across all correspondences */
    const int32_t max_pairs = 2400;
    double *centers = (double *)glorp_malloc((size_t)max_pairs * sizeof(double));
    double *radii = (double *)glorp_malloc((size_t)max_pairs * sizeof(double));
    int32_t m = 0;

    for (int32_t i = 0; i < n && m < max_pairs; i++) {
        for (int32_t j = i + 1; j < n && m < max_pairs; j += 3) {
            double da = v_norm(v_sub(prob.src[j], prob.src[i]));
            double db = v_norm(v_sub(prob.dst[j], prob.dst[i]));
            if (da < 0.25) continue;
            double s_ij = db / da;
            if (s_ij < 0.2 || s_ij > 5.0) continue;
            double r_ij = (2.0 * prob.noise_bound) / da;
            centers[m] = s_ij;
            radii[m] = r_ij;
            m++;
        }
    }
    double s_est = adaptive_voting_1d(centers, radii, m);
    glorp_free(centers);
    glorp_free(radii);
    return s_est;
}

/* Stage 2: Parallel Maximum Clique (PMC) consistency graph pruning */
static void pmc_search(
    int32_t n, const uint8_t *adj, const int32_t *cores,
    int32_t *cand, int32_t cand_sz,
    int32_t *cur, int32_t cur_sz,
    int32_t *best, int32_t &best_sz)
{
    if (cand_sz == 0) {
        if (cur_sz > best_sz) {
            best_sz = cur_sz;
            for (int32_t i = 0; i < cur_sz; i++) best[i] = cur[i];
        }
        return;
    }

    /* Greedy graph coloring upper bound on candidate set */
    int32_t *colors = (int32_t *)glorp_malloc((size_t)cand_sz * sizeof(int32_t));
    int32_t max_col = 0;
    for (int32_t i = 0; i < cand_sz; i++) {
        int32_t u = cand[i];
        uint64_t used_mask = 0;
        for (int32_t j = 0; j < i; j++) {
            int32_t v = cand[j];
            if (adj[u * n + v] && colors[j] < 64) {
                used_mask |= (1ULL << colors[j]);
            }
        }
        int32_t c = 0;
        while (c < 63 && ((used_mask >> c) & 1ULL)) c++;
        colors[i] = c;
        if (c + 1 > max_col) max_col = c + 1;
    }

    if (cur_sz + max_col <= best_sz) {
        glorp_free(colors);
        return;
    }

    int32_t *next_cand = (int32_t *)glorp_malloc((size_t)cand_sz * sizeof(int32_t));
    for (int32_t idx = cand_sz - 1; idx >= 0; idx--) {
        if (cur_sz + colors[idx] + 1 <= best_sz) break;
        int32_t u = cand[idx];
        if (cur_sz + cores[u] + 1 <= best_sz) continue;

        int32_t nc = 0;
        for (int32_t j = 0; j < idx; j++) {
            int32_t v = cand[j];
            if (adj[u * n + v]) next_cand[nc++] = v;
        }
        cur[cur_sz] = u;
        pmc_search(n, adj, cores, next_cand, nc, cur, cur_sz + 1, best, best_sz);
    }

    glorp_free(colors);
    glorp_free(next_cand);
}

int32_t find_max_clique_pmc(const PcrProblem &prob, double scale_est, int32_t *clique_out, uint64_t *gc_digest_out) {
    const int32_t n = prob.n;
    uint8_t *adj = (uint8_t *)glorp_calloc((size_t)(n * n), sizeof(uint8_t));
    int32_t *deg = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    const double delta = 2.6 * prob.noise_bound;

    for (int32_t i = 0; i < n; i++) {
        for (int32_t j = i + 1; j < n; j++) {
            double da = v_norm(v_sub(prob.src[j], prob.src[i]));
            double db = v_norm(v_sub(prob.dst[j], prob.dst[i]));
            if (fabs(db - scale_est * da) <= delta) {
                adj[i * n + j] = 1;
                adj[j * n + i] = 1;
                deg[i]++;
                deg[j]++;
            }
        }
    }

    /* K-core decomposition */
    int32_t *rem_deg = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *cores = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    uint8_t *removed = (uint8_t *)glorp_calloc((size_t)n, sizeof(uint8_t));
    int32_t *order = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) rem_deg[i] = deg[i];

    int32_t cur_k = 0;
    for (int32_t step = 0; step < n; step++) {
        int32_t u = -1, min_d = 0x7fffffff;
        for (int32_t i = 0; i < n; i++) {
            if (!removed[i] && rem_deg[i] < min_d) {
                min_d = rem_deg[i];
                u = i;
            }
        }
        if (min_d > cur_k) cur_k = min_d;
        cores[u] = cur_k;
        removed[u] = 1;
        order[step] = u;
        for (int32_t v = 0; v < n; v++) {
            if (!removed[v] && adj[u * n + v]) rem_deg[v]--;
        }
    }

    /* Initial greedy clique lower bound from highest core vertex */
    int32_t best_sz = 0;
    int32_t *cur = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *cand = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    int32_t seed_v = order[n - 1];
    clique_out[best_sz++] = seed_v;
    for (int32_t step = n - 2; step >= 0; step--) {
        int32_t v = order[step];
        bool ok = true;
        for (int32_t c = 0; c < best_sz; c++) {
            if (!adj[v * n + clique_out[c]]) { ok = false; break; }
        }
        if (ok) clique_out[best_sz++] = v;
    }

    /* Filter candidates with core >= best_sz - 1 */
    int32_t cand_sz = 0;
    for (int32_t step = 0; step < n; step++) {
        int32_t u = order[step];
        if (cores[u] >= best_sz - 1) cand[cand_sz++] = u;
    }
    pmc_search(n, adj, cores, cand, cand_sz, cur, 0, clique_out, best_sz);

    gc_pmc_load_graph(n, adj, cores, clique_out, best_sz);
    *gc_digest_out = gc_pmc_verify_clique();

    glorp_free(adj);
    glorp_free(deg);
    glorp_free(rem_deg);
    glorp_free(cores);
    glorp_free(removed);
    glorp_free(order);
    glorp_free(cur);
    glorp_free(cand);
    return best_sz;
}

} // namespace teaser
