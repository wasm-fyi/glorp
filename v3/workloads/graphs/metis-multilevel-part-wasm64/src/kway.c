#include "kway.h"
#include "bisect.h"
#include "glorp_shim.h"

static void recursive_split(Graph *g, int32_t *part_out, int32_t part_offset, int32_t nparts,
                            uint64_t seed, int32_t *total_levels) {
    if (nparts <= 1) {
        for (int32_t u = 0; u < g->nvtxs; u++) {
            part_out[u] = part_offset;
        }
        return;
    }

    int32_t left_k = nparts / 2;
    int32_t right_k = nparts - left_k;
    int64_t target_w0 = (g->tvwgt * (int64_t)left_k) / (int64_t)nparts;

    int32_t *bipart = (int32_t *)glorp_malloc((size_t)g->nvtxs * sizeof(int32_t));
    multilevel_bisect(g, bipart, target_w0, seed, total_levels);

    /* Extract left subgraph (part == 0) */
    int32_t *orig0 = NULL;
    Graph *sub0 = graph_extract_subgraph(g, bipart, 0, &orig0);
    int32_t *sub_part0 = (int32_t *)glorp_malloc((size_t)(sub0->nvtxs > 0 ? sub0->nvtxs : 1) * sizeof(int32_t));
    recursive_split(sub0, sub_part0, part_offset, left_k, seed ^ 0x9E3779B97F4A7C15ULL, total_levels);
    for (int32_t i = 0; i < sub0->nvtxs; i++) {
        part_out[orig0[i]] = sub_part0[i];
    }
    glorp_free(sub_part0);
    glorp_free(orig0);
    graph_free(sub0);

    /* Extract right subgraph (part == 1) */
    int32_t *orig1 = NULL;
    Graph *sub1 = graph_extract_subgraph(g, bipart, 1, &orig1);
    int32_t *sub_part1 = (int32_t *)glorp_malloc((size_t)(sub1->nvtxs > 0 ? sub1->nvtxs : 1) * sizeof(int32_t));
    recursive_split(sub1, sub_part1, part_offset + left_k, right_k, seed ^ 0xBF58476D1CE4E5B9ULL, total_levels);
    for (int32_t i = 0; i < sub1->nvtxs; i++) {
        part_out[orig1[i]] = sub_part1[i];
    }
    glorp_free(sub_part1);
    glorp_free(orig1);
    graph_free(sub1);

    glorp_free(bipart);
}

void recursive_kway_partition(Graph *g, int32_t nparts, int32_t *part, uint64_t seed, int32_t *out_total_levels) {
    if (out_total_levels) *out_total_levels = 0;
    recursive_split(g, part, 0, nparts, seed, out_total_levels);
}

/* Direct k-way boundary greedy refinement (METIS kway polish). */
int64_t kway_boundary_refine(const Graph *g, int32_t nparts, int32_t *part, int32_t tol_milli, int32_t max_passes) {
    int32_t n = g->nvtxs;
    int64_t ideal_w = g->tvwgt / (int64_t)nparts;
    int64_t max_pw = (g->tvwgt * (int64_t)tol_milli) / ((int64_t)nparts * 1000LL);
    int64_t min_pw = (ideal_w * 900LL) / 1000LL;
    if (max_pw < ideal_w + 8) max_pw = ideal_w + 8;

    int64_t *pwgt = (int64_t *)glorp_calloc((size_t)nparts, sizeof(int64_t));
    int32_t *id = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *ed = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *bnd = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *bnd_pos = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *nbr_wgt = (int32_t *)glorp_calloc((size_t)nparts, sizeof(int32_t));
    int32_t *nbr_stamp = (int32_t *)glorp_calloc((size_t)nparts, sizeof(int32_t));
    int32_t *nbr_list = (int32_t *)glorp_malloc((size_t)nparts * sizeof(int32_t));

    int32_t nbnd = 0;
    int64_t cur_cut = 0;
    for (int32_t u = 0; u < n; u++) {
        int32_t pu = part[u];
        pwgt[pu] += (int64_t)g->vwgt[u];
        int32_t iu = 0, eu = 0;
        for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
            if (part[g->adjncy[e]] == pu) iu += g->adjwgt[e];
            else eu += g->adjwgt[e];
        }
        id[u] = iu;
        ed[u] = eu;
        cur_cut += (int64_t)eu;
        if (eu > 0) {
            bnd_pos[u] = nbnd;
            bnd[nbnd++] = u;
        } else {
            bnd_pos[u] = -1;
        }
    }
    cur_cut /= 2;

    int32_t stamp = 0;
    for (int32_t pass = 0; pass < max_passes; pass++) {
        int32_t moved = 0;
        /* Snapshot current boundary count so pass iterates cleanly */
        int32_t limit = nbnd;
        for (int32_t bi = 0; bi < limit; bi++) {
            int32_t u = bnd[bi];
            if (ed[u] <= 0) continue;

            int32_t from = part[u];
            int64_t vw = (int64_t)g->vwgt[u];
            if (pwgt[from] - vw < min_pw && pwgt[from] <= max_pw) continue;

            stamp++;
            int32_t ncand = 0;
            for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
                int32_t pv = part[g->adjncy[e]];
                if (pv == from) continue;
                if (nbr_stamp[pv] != stamp) {
                    nbr_stamp[pv] = stamp;
                    nbr_wgt[pv] = g->adjwgt[e];
                    nbr_list[ncand++] = pv;
                } else {
                    nbr_wgt[pv] += g->adjwgt[e];
                }
            }

            int32_t best_to = -1;
            int32_t best_gain = 0;
            int32_t need_balance = (pwgt[from] > max_pw);

            for (int32_t k = 0; k < ncand; k++) {
                int32_t to = nbr_list[k];
                if (pwgt[to] + vw > max_pw) continue;
                int32_t gain = nbr_wgt[to] - id[u];
                if (need_balance) {
                    if (best_to < 0 || gain > best_gain) {
                        best_to = to;
                        best_gain = gain;
                    }
                } else {
                    if (gain > best_gain ||
                        (gain == 0 && best_to < 0 && pwgt[to] + vw < pwgt[from])) {
                        best_to = to;
                        best_gain = gain;
                    }
                }
            }

            if (best_to < 0) continue;

            /* Commit k-way boundary move */
            part[u] = best_to;
            pwgt[from] -= vw;
            pwgt[best_to] += vw;
            cur_cut -= (int64_t)best_gain;

            int32_t new_id = nbr_wgt[best_to];
            int32_t new_ed = id[u] + ed[u] - new_id;
            id[u] = new_id;
            ed[u] = new_ed;
            moved++;

            for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
                int32_t v = g->adjncy[e];
                int32_t w = g->adjwgt[e];
                int32_t pv = part[v];
                if (pv == from) {
                    id[v] -= w;
                    ed[v] += w;
                    if (bnd_pos[v] < 0 && ed[v] > 0) {
                        bnd_pos[v] = nbnd;
                        bnd[nbnd++] = v;
                    }
                } else if (pv == best_to) {
                    id[v] += w;
                    ed[v] -= w;
                }
            }
        }
        if (moved == 0) break;
    }

    glorp_free(nbr_list);
    glorp_free(nbr_stamp);
    glorp_free(nbr_wgt);
    glorp_free(bnd_pos);
    glorp_free(bnd);
    glorp_free(ed);
    glorp_free(id);
    glorp_free(pwgt);
    return cur_cut;
}
