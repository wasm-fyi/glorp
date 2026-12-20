#include "bisect.h"
#include "coarsen.h"
#include "glorp_shim.h"

/* Indexed binary max-heap over vertex IDs keyed by integer FM gain. */
typedef struct GainHeap {
    int32_t *nodes; /* heap array of vertex IDs */
    int32_t *keys;  /* gain key per vertex (indexed by vertex ID) */
    int32_t *pos;   /* position in heap, or -1 if absent (indexed by vertex ID) */
    int32_t size;
} GainHeap;

static void heap_swap(GainHeap *h, int32_t i, int32_t j) {
    int32_t vi = h->nodes[i];
    int32_t vj = h->nodes[j];
    h->nodes[i] = vj;
    h->nodes[j] = vi;
    h->pos[vj] = i;
    h->pos[vi] = j;
}

static void heap_sift_up(GainHeap *h, int32_t i) {
    while (i > 0) {
        int32_t p = (i - 1) >> 1;
        int32_t vi = h->nodes[i];
        int32_t vp = h->nodes[p];
        if (h->keys[vi] > h->keys[vp] || (h->keys[vi] == h->keys[vp] && vi < vp)) {
            heap_swap(h, i, p);
            i = p;
        } else {
            break;
        }
    }
}

static void heap_sift_down(GainHeap *h, int32_t i) {
    for (;;) {
        int32_t l = (i << 1) + 1;
        if (l >= h->size) break;
        int32_t best = l;
        int32_t r = l + 1;
        if (r < h->size) {
            int32_t vl = h->nodes[l];
            int32_t vr = h->nodes[r];
            if (h->keys[vr] > h->keys[vl] || (h->keys[vr] == h->keys[vl] && vr < vl)) {
                best = r;
            }
        }
        int32_t vi = h->nodes[i];
        int32_t vb = h->nodes[best];
        if (h->keys[vb] > h->keys[vi] || (h->keys[vb] == h->keys[vi] && vb < vi)) {
            heap_swap(h, i, best);
            i = best;
        } else {
            break;
        }
    }
}

static void heap_insert(GainHeap *h, int32_t v, int32_t key) {
    h->keys[v] = key;
    if (h->pos[v] >= 0) {
        int32_t i = h->pos[v];
        heap_sift_up(h, i);
        heap_sift_down(h, h->pos[v]);
        return;
    }
    int32_t idx = h->size++;
    h->nodes[idx] = v;
    h->pos[v] = idx;
    heap_sift_up(h, idx);
}

static void heap_remove(GainHeap *h, int32_t v) {
    int32_t idx = h->pos[v];
    if (idx < 0) return;
    int32_t last = --h->size;
    h->pos[v] = -1;
    if (idx < last) {
        int32_t vl = h->nodes[last];
        h->nodes[idx] = vl;
        h->pos[vl] = idx;
        heap_sift_up(h, idx);
        heap_sift_down(h, h->pos[vl]);
    }
}

static int32_t heap_pop(GainHeap *h) {
    if (h->size <= 0) return -1;
    int32_t top = h->nodes[0];
    heap_remove(h, top);
    return top;
}

/* Boundary Fiduccia-Mattheyses 2-way refinement. */
int64_t fm_2way_refine(const Graph *g, int32_t *part, int64_t target_w0, int32_t tol_milli, int32_t max_passes) {
    int32_t n = g->nvtxs;
    if (n <= 1) return 0;

    int64_t target_w1 = g->tvwgt - target_w0;
    int64_t max_w0 = (target_w0 * (int64_t)tol_milli) / 1000LL;
    int64_t max_w1 = (target_w1 * (int64_t)tol_milli) / 1000LL;
    if (max_w0 < target_w0 + 4) max_w0 = target_w0 + 4;
    if (max_w1 < target_w1 + 4) max_w1 = target_w1 + 4;

    int32_t *id = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *ed = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    uint8_t *locked = (uint8_t *)glorp_malloc((size_t)n * sizeof(uint8_t));
    int32_t *swaps = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    int32_t *keys = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *pos = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *nodes0 = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *nodes1 = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));

    GainHeap pq[2];
    pq[0].nodes = nodes0; pq[0].keys = keys; pq[0].pos = pos; pq[0].size = 0;
    pq[1].nodes = nodes1; pq[1].keys = keys; pq[1].pos = pos; pq[1].size = 0;

    int64_t pwgt[2] = {0, 0};
    int64_t cur_cut = 0;
    for (int32_t u = 0; u < n; u++) {
        int32_t pu = part[u];
        pwgt[pu] += (int64_t)g->vwgt[u];
        int32_t iu = 0, eu = 0;
        for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
            int32_t v = g->adjncy[e];
            if (part[v] == pu) iu += g->adjwgt[e];
            else eu += g->adjwgt[e];
        }
        id[u] = iu;
        ed[u] = eu;
        cur_cut += (int64_t)eu;
    }
    cur_cut /= 2;

    int32_t move_limit = n / 8;
    if (move_limit < 32) move_limit = 32;
    if (move_limit > 256) move_limit = 256;

    for (int32_t pass = 0; pass < max_passes; pass++) {
        pq[0].size = 0;
        pq[1].size = 0;
        for (int32_t u = 0; u < n; u++) {
            locked[u] = 0;
            pos[u] = -1;
            if (ed[u] > 0) {
                heap_insert(&pq[part[u]], u, ed[u] - id[u]);
            }
        }

        int64_t best_cut = cur_cut;
        int64_t best_imb = (pwgt[0] > target_w0) ? (pwgt[0] - target_w0) : (target_w0 - pwgt[0]);
        int32_t best_step = 0;
        int32_t nswaps = 0;
        int32_t since_best = 0;

        while (pq[0].size > 0 || pq[1].size > 0) {
            int32_t from = -1;
            int64_t over0 = pwgt[0] - target_w0;
            int64_t over1 = pwgt[1] - target_w1;

            if (pwgt[0] > max_w0 && pq[0].size > 0) {
                from = 0;
            } else if (pwgt[1] > max_w1 && pq[1].size > 0) {
                from = 1;
            } else if (pq[0].size > 0 && pq[1].size > 0) {
                int32_t g0 = keys[pq[0].nodes[0]];
                int32_t g1 = keys[pq[1].nodes[0]];
                if (g0 > g1) from = 0;
                else if (g1 > g0) from = 1;
                else from = (over0 >= over1) ? 0 : 1;
            } else if (pq[0].size > 0) {
                from = 0;
            } else {
                from = 1;
            }

            int32_t u = heap_pop(&pq[from]);
            if (u < 0) break;
            int32_t to = 1 - from;

            /* Move u from -> to */
            locked[u] = 1;
            part[u] = to;
            swaps[nswaps++] = u;

            int32_t gain = ed[u] - id[u];
            cur_cut -= (int64_t)gain;
            int32_t tmp_d = id[u];
            id[u] = ed[u];
            ed[u] = tmp_d;
            pwgt[from] -= (int64_t)g->vwgt[u];
            pwgt[to] += (int64_t)g->vwgt[u];

            /* Update neighbors' id/ed and boundary heap membership */
            for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
                int32_t v = g->adjncy[e];
                int32_t w = g->adjwgt[e];
                int32_t pv = part[v];
                if (pv == to) {
                    id[v] += w;
                    ed[v] -= w;
                } else {
                    id[v] -= w;
                    ed[v] += w;
                }
                if (!locked[v]) {
                    if (ed[v] > 0) {
                        heap_insert(&pq[pv], v, ed[v] - id[v]);
                    } else if (pos[v] >= 0) {
                        heap_remove(&pq[pv], v);
                    }
                }
            }

            int64_t imb = (pwgt[0] > target_w0) ? (pwgt[0] - target_w0) : (target_w0 - pwgt[0]);
            int32_t balanced = (pwgt[0] <= max_w0 && pwgt[1] <= max_w1);
            int32_t prev_balanced = (best_imb <= (max_w0 - target_w0) && best_imb <= (max_w1 - target_w1));

            if (balanced) {
                if (!prev_balanced || cur_cut < best_cut || (cur_cut == best_cut && imb < best_imb)) {
                    best_cut = cur_cut;
                    best_imb = imb;
                    best_step = nswaps;
                    since_best = 0;
                } else {
                    since_best++;
                }
            } else if (!prev_balanced && imb < best_imb) {
                best_cut = cur_cut;
                best_imb = imb;
                best_step = nswaps;
                since_best = 0;
            } else {
                since_best++;
            }

            if (since_best >= move_limit && best_step > 0) {
                break;
            }
            if (since_best >= move_limit * 2) {
                break;
            }
        }

        /* Roll back moves after best_step */
        for (int32_t i = nswaps - 1; i >= best_step; i--) {
            int32_t u = swaps[i];
            int32_t cur_p = part[u];
            int32_t orig_p = 1 - cur_p;
            part[u] = orig_p;
            int32_t gain = ed[u] - id[u];
            cur_cut -= (int64_t)gain;
            int32_t tmp_d = id[u];
            id[u] = ed[u];
            ed[u] = tmp_d;
            pwgt[cur_p] -= (int64_t)g->vwgt[u];
            pwgt[orig_p] += (int64_t)g->vwgt[u];
            for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
                int32_t v = g->adjncy[e];
                int32_t w = g->adjwgt[e];
                if (part[v] == orig_p) {
                    id[v] += w;
                    ed[v] -= w;
                } else {
                    id[v] -= w;
                    ed[v] += w;
                }
            }
        }

        if (best_step == 0) break;
    }

    glorp_free(nodes1);
    glorp_free(nodes0);
    glorp_free(pos);
    glorp_free(keys);
    glorp_free(swaps);
    glorp_free(locked);
    glorp_free(ed);
    glorp_free(id);
    return cur_cut;
}

/* Finds a pseudo-peripheral vertex via BFS starting from `seed_v`. */
static int32_t bfs_farthest(const Graph *g, int32_t seed_v, int32_t *queue, uint8_t *vis) {
    int32_t n = g->nvtxs;
    for (int32_t i = 0; i < n; i++) vis[i] = 0;
    int32_t qh = 0, qt = 0;
    queue[qt++] = seed_v;
    vis[seed_v] = 1;
    int32_t last = seed_v;
    while (qh < qt) {
        int32_t u = queue[qh++];
        last = u;
        for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
            int32_t v = g->adjncy[e];
            if (!vis[v]) {
                vis[v] = 1;
                queue[qt++] = v;
            }
        }
    }
    return last;
}

/* Multi-trial Greedy Graph Growing Partitioning (GGGP) + FM polish on the coarsest graph. */
static int64_t initial_bisection(const Graph *g, int32_t *best_part, int64_t target_w0, uint64_t seed) {
    int32_t n = g->nvtxs;
    if (n <= 1) {
        if (n == 1) best_part[0] = 0;
        return 0;
    }

    int32_t *cand_part = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *gain = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    uint8_t *in_p0 = (uint8_t *)glorp_malloc((size_t)n * sizeof(uint8_t));
    int32_t *queue = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    uint8_t *vis = (uint8_t *)glorp_malloc((size_t)n * sizeof(uint8_t));

    uint64_t rng = seed;
    int64_t best_cut = (int64_t)1 << 60;
    const int32_t num_trials = 6;

    for (int32_t trial = 0; trial < num_trials; trial++) {
        int32_t start = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        if ((trial & 1) == 0) {
            /* Double-BFS pseudo-peripheral start */
            start = bfs_farthest(g, start, queue, vis);
            start = bfs_farthest(g, start, queue, vis);
        }

        for (int32_t u = 0; u < n; u++) {
            cand_part[u] = 1;
            in_p0[u] = 0;
            int32_t deg_w = 0;
            for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
                deg_w += g->adjwgt[e];
            }
            gain[u] = -deg_w; /* gain of moving u from part 1 to part 0 */
        }

        int64_t w0 = 0;
        int32_t next_v = start;
        while (w0 < target_w0 && next_v >= 0) {
            cand_part[next_v] = 0;
            in_p0[next_v] = 1;
            w0 += (int64_t)g->vwgt[next_v];

            for (int32_t e = g->xadj[next_v]; e < g->xadj[next_v + 1]; e++) {
                int32_t v = g->adjncy[e];
                if (!in_p0[v]) {
                    gain[v] += 2 * g->adjwgt[e];
                }
            }

            if (w0 >= target_w0) break;

            /* Pick highest-gain remaining vertex in part 1 */
            int32_t pick = -1;
            int32_t pick_g = -0x3FFFFFFF;
            for (int32_t u = 0; u < n; u++) {
                if (!in_p0[u] && gain[u] > pick_g) {
                    pick_g = gain[u];
                    pick = u;
                }
            }
            next_v = pick;
        }

        int64_t cut = fm_2way_refine(g, cand_part, target_w0, 1020, 8);
        if (cut < best_cut) {
            best_cut = cut;
            for (int32_t u = 0; u < n; u++) best_part[u] = cand_part[u];
        }
    }

    glorp_free(vis);
    glorp_free(queue);
    glorp_free(in_p0);
    glorp_free(gain);
    glorp_free(cand_part);
    return best_cut;
}

int64_t multilevel_bisect(Graph *g, int32_t *part, int64_t target_w0, uint64_t seed, int32_t *out_levels) {
    CoarsenHierarchy h;
    coarsen_build_hierarchy(g, 48, seed, &h);
    if (out_levels) *out_levels += h.num_levels;

    int32_t top = h.num_levels - 1;
    Graph *coarsest = h.levels[top].graph;
    int32_t *cur_part = (int32_t *)glorp_malloc((size_t)coarsest->nvtxs * sizeof(int32_t));
    int64_t cut = initial_bisection(coarsest, cur_part, target_w0, seed ^ 0xA5A5F00DULL);

    /* Uncoarsen level by level: project partition + Boundary FM polish */
    for (int32_t lvl = top - 1; lvl >= 0; lvl--) {
        Graph *fine = h.levels[lvl].graph;
        int32_t *cmap = h.levels[lvl].cmap;
        int32_t *fine_part = (lvl == 0) ? part : (int32_t *)glorp_malloc((size_t)fine->nvtxs * sizeof(int32_t));

        for (int32_t u = 0; u < fine->nvtxs; u++) {
            fine_part[u] = cur_part[cmap[u]];
        }
        glorp_free(cur_part);
        cur_part = fine_part;

        int32_t tol = (lvl == 0) ? 1015 : 1025;
        int32_t passes = (lvl == 0) ? 8 : 5;
        cut = fm_2way_refine(fine, cur_part, target_w0, tol, passes);
    }

    if (top == 0) {
        for (int32_t u = 0; u < g->nvtxs; u++) part[u] = cur_part[u];
        glorp_free(cur_part);
    }

    coarsen_free_hierarchy(&h);
    return cut;
}
