#include "coarsen.h"
#include "glorp_shim.h"

/* Sorted Heavy-Edge Matching (SHEM) + O(|E|) graph contraction. */
static Graph *coarsen_one_step(const Graph *g, int32_t *cmap, int64_t max_vwgt, uint64_t *rng) {
    int32_t n = g->nvtxs;
    int32_t *match = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *perm = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *order = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    /* Bucket-sort vertices by degree (low-degree first, randomized within buckets) */
    int32_t max_deg = 0;
    for (int32_t u = 0; u < n; u++) {
        match[u] = -1;
        perm[u] = u;
        int32_t d = g->xadj[u + 1] - g->xadj[u];
        if (d > max_deg) max_deg = d;
    }
    if (max_deg > 64) max_deg = 64;

    /* Fisher-Yates shuffle for deterministic tie-breaking */
    for (int32_t i = n - 1; i > 0; i--) {
        int32_t j = (int32_t)(glorp_splitmix64(rng) % (uint64_t)(i + 1));
        int32_t tmp = perm[i];
        perm[i] = perm[j];
        perm[j] = tmp;
    }

    int32_t *bcount = (int32_t *)glorp_calloc((size_t)(max_deg + 2), sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) {
        int32_t u = perm[i];
        int32_t d = g->xadj[u + 1] - g->xadj[u];
        if (d > max_deg) d = max_deg;
        bcount[d + 1]++;
    }
    for (int32_t d = 0; d <= max_deg; d++) {
        bcount[d + 1] += bcount[d];
    }
    for (int32_t i = 0; i < n; i++) {
        int32_t u = perm[i];
        int32_t d = g->xadj[u + 1] - g->xadj[u];
        if (d > max_deg) d = max_deg;
        order[bcount[d]++] = u;
    }
    glorp_free(bcount);
    glorp_free(perm);

    /* Heavy-edge matching pass */
    int32_t cn = 0;
    for (int32_t i = 0; i < n; i++) {
        int32_t u = order[i];
        if (match[u] != -1) continue;

        int32_t best_v = u;
        int32_t best_w = -1;
        int64_t vu_w = (int64_t)g->vwgt[u];

        if (vu_w < max_vwgt) {
            for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
                int32_t v = g->adjncy[e];
                if (match[v] == -1 && vu_w + (int64_t)g->vwgt[v] <= max_vwgt) {
                    int32_t w = g->adjwgt[e];
                    if (w > best_w) {
                        best_w = w;
                        best_v = v;
                    }
                }
            }
        }

        match[u] = best_v;
        match[best_v] = u;
        cmap[u] = cn;
        cmap[best_v] = cn;
        cn++;
    }
    glorp_free(order);

    /* Build inverse representative list: for each coarse vertex c, store u and optional partner v */
    int32_t *rep_u = (int32_t *)glorp_malloc((size_t)cn * sizeof(int32_t));
    int32_t *rep_v = (int32_t *)glorp_malloc((size_t)cn * sizeof(int32_t));
    for (int32_t c = 0; c < cn; c++) {
        rep_u[c] = -1;
        rep_v[c] = -1;
    }
    for (int32_t u = 0; u < n; u++) {
        int32_t c = cmap[u];
        if (rep_u[c] == -1) {
            rep_u[c] = u;
        } else {
            rep_v[c] = u;
        }
    }
    glorp_free(match);

    /* Contract edges using timestamped dense accumulator (O(|V| + |E|)) */
    int32_t *htable = (int32_t *)glorp_malloc((size_t)cn * sizeof(int32_t));
    int32_t *hstamp = (int32_t *)glorp_calloc((size_t)cn, sizeof(int32_t));
    int32_t *cxadj = (int32_t *)glorp_malloc((size_t)(cn + 1) * sizeof(int32_t));
    int32_t *cadj = (int32_t *)glorp_malloc((size_t)(g->nedges > 0 ? g->nedges : 1) * sizeof(int32_t));
    int32_t *cwgt = (int32_t *)glorp_malloc((size_t)(g->nedges > 0 ? g->nedges : 1) * sizeof(int32_t));
    int32_t *cvwgt = (int32_t *)glorp_malloc((size_t)cn * sizeof(int32_t));

    int32_t stamp = 0;
    int32_t cnedges = 0;
    cxadj[0] = 0;

    for (int32_t c = 0; c < cn; c++) {
        stamp++;
        int32_t u = rep_u[c];
        int32_t v = rep_v[c];
        cvwgt[c] = g->vwgt[u] + (v >= 0 ? g->vwgt[v] : 0);

        int32_t row_start = cnedges;
        /* Edges incident to u */
        for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
            int32_t tc = cmap[g->adjncy[e]];
            if (tc == c) continue;
            if (hstamp[tc] != stamp) {
                hstamp[tc] = stamp;
                htable[tc] = cnedges;
                cadj[cnedges] = tc;
                cwgt[cnedges] = g->adjwgt[e];
                cnedges++;
            } else {
                cwgt[htable[tc]] += g->adjwgt[e];
            }
        }
        /* Edges incident to partner v (if matched) */
        if (v >= 0) {
            for (int32_t e = g->xadj[v]; e < g->xadj[v + 1]; e++) {
                int32_t tc = cmap[g->adjncy[e]];
                if (tc == c) continue;
                if (hstamp[tc] != stamp) {
                    hstamp[tc] = stamp;
                    htable[tc] = cnedges;
                    cadj[cnedges] = tc;
                    cwgt[cnedges] = g->adjwgt[e];
                    cnedges++;
                } else {
                    cwgt[htable[tc]] += g->adjwgt[e];
                }
            }
        }
        (void)row_start;
        cxadj[c + 1] = cnedges;
    }

    glorp_free(hstamp);
    glorp_free(htable);
    glorp_free(rep_v);
    glorp_free(rep_u);

    Graph *cg = graph_alloc(cn, cnedges);
    if (cg) {
        cg->tvwgt = g->tvwgt;
        for (int32_t i = 0; i <= cn; i++) cg->xadj[i] = cxadj[i];
        for (int32_t i = 0; i < cn; i++) cg->vwgt[i] = cvwgt[i];
        for (int32_t i = 0; i < cnedges; i++) {
            cg->adjncy[i] = cadj[i];
            cg->adjwgt[i] = cwgt[i];
        }
    }

    glorp_free(cvwgt);
    glorp_free(cwgt);
    glorp_free(cadj);
    glorp_free(cxadj);
    return cg;
}

void coarsen_build_hierarchy(Graph *root, int32_t coarsen_to, uint64_t seed, CoarsenHierarchy *h) {
    h->num_levels = 1;
    h->levels[0].graph = root;
    h->levels[0].cmap = NULL;

    uint64_t rng = seed;
    int64_t max_vwgt = (int64_t)(1.5 * (double)root->tvwgt / (double)(coarsen_to > 1 ? coarsen_to : 1));
    if (max_vwgt < 4) max_vwgt = 4;

    while (h->num_levels < MAX_COARSEN_LEVELS) {
        Graph *cur = h->levels[h->num_levels - 1].graph;
        if (cur->nvtxs <= coarsen_to) break;

        int32_t *cmap = (int32_t *)glorp_malloc((size_t)cur->nvtxs * sizeof(int32_t));
        Graph *next = coarsen_one_step(cur, cmap, max_vwgt, &rng);
        if (!next) {
            glorp_free(cmap);
            break;
        }
        /* Stop if coarsening ratio stalled (> 85% vertices remained) */
        if (next->nvtxs > (cur->nvtxs * 85) / 100) {
            graph_free(next);
            glorp_free(cmap);
            break;
        }
        h->levels[h->num_levels - 1].cmap = cmap;
        h->levels[h->num_levels].graph = next;
        h->levels[h->num_levels].cmap = NULL;
        h->num_levels++;
    }
}

void coarsen_free_hierarchy(CoarsenHierarchy *h) {
    for (int32_t l = 0; l < h->num_levels; l++) {
        glorp_free(h->levels[l].cmap);
        h->levels[l].cmap = NULL;
        if (l > 0) {
            graph_free(h->levels[l].graph);
            h->levels[l].graph = NULL;
        }
    }
    h->num_levels = 0;
}
