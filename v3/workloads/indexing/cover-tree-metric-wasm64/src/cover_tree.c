#include "cover_tree.h"
#include "glorp_shim.h"
#include <stdlib.h>
#include <string.h>

static inline float level_radius(int32_t level) {
    // 2^level for level in [-12, 7]
    if (level >= 0) {
        return (float)(1u << (uint32_t)level);
    }
    return 1.0f / (float)(1u << (uint32_t)(-level));
}

static int32_t ct_alloc_node(CoverTree *ct, int32_t pt_id, int32_t level) {
    if (ct->num_nodes >= ct->cap_nodes) {
        int32_t new_cap = ct->cap_nodes * 2;
        ct->nodes = (CTNode *)glorp_realloc(ct->nodes, (size_t)new_cap * sizeof(CTNode));
        ct->cap_nodes = new_cap;
    }
    int32_t id = ct->num_nodes++;
    ct->nodes[id].pt_id = pt_id;
    ct->nodes[id].level = level;
    ct->nodes[id].first_child = -1;
    ct->nodes[id].num_children = 0;
    ct->nodes[id].next_sibling = -1;
    return id;
}

static void ct_add_child(CoverTree *ct, int32_t parent_id, int32_t child_id) {
    CTNode *p = &ct->nodes[parent_id];
    ct->nodes[child_id].next_sibling = p->first_child;
    p->first_child = child_id;
    p->num_children++;
}

// Ensure node has an explicit self-child at level-1 when attaching another child at level-1
static int32_t ct_ensure_self_child(CoverTree *ct, int32_t node_id) {
    int32_t lvl = ct->nodes[node_id].level;
    int32_t pt = ct->nodes[node_id].pt_id;
    int32_t c = ct->nodes[node_id].first_child;
    while (c != -1) {
        if (ct->nodes[c].pt_id == pt) {
            return c;
        }
        c = ct->nodes[c].next_sibling;
    }
    int32_t sc = ct_alloc_node(ct, pt, lvl - 1);
    ct_add_child(ct, node_id, sc);
    return sc;
}

typedef struct {
    int32_t node_id;
    float dist;
} CandNode;

static int ct_insert_rec(CoverTree *ct, int32_t pt_id, const float *p_vec,
                         const CandNode *qi, int32_t n_qi, int32_t level) {
    if (level <= MIN_LEVEL) {
        return 0;
    }

    float r_cov = level_radius(level); // 2^level

    // Build Q = all children (including implicit self-child) of nodes in Q_i
    int32_t q_cap = n_qi * 16 + 16;
    CandNode *q_all = (CandNode *)glorp_malloc((size_t)q_cap * sizeof(CandNode));
    int32_t n_q = 0;
    float d_min = 1e30f;

    for (int32_t idx = 0; idx < n_qi; idx++) {
        int32_t nid = qi[idx].node_id;
        CTNode *node = &ct->nodes[nid];
        int has_self = 0;
        int32_t c = node->first_child;
        while (c != -1) {
            if (ct->nodes[c].pt_id == node->pt_id) has_self = 1;
            float d = metric_dist_simd(p_vec, ct->points + (size_t)ct->nodes[c].pt_id * DIMS);
            ct->dist_evals++;
            if (d < d_min) d_min = d;
            if (n_q >= q_cap) {
                q_cap *= 2;
                q_all = (CandNode *)glorp_realloc(q_all, (size_t)q_cap * sizeof(CandNode));
            }
            q_all[n_q].node_id = c;
            q_all[n_q].dist = d;
            n_q++;
            c = ct->nodes[c].next_sibling;
        }
        if (!has_self) {
            // Implicit self-child has same pt_id as nid, so distance is already qi[idx].dist!
            float d = qi[idx].dist;
            if (d < d_min) d_min = d;
            if (n_q >= q_cap) {
                q_cap *= 2;
                q_all = (CandNode *)glorp_realloc(q_all, (size_t)q_cap * sizeof(CandNode));
            }
            // Encode implicit self-child via negative node_id - 1? Better: materialize lazily only if needed!
            // Store parent nid with a flag? Actually only materialize if selected into Q_{i-1} or parent!
            q_all[n_q].node_id = -(nid + 1); // negative means implicit self-child of `nid`
            q_all[n_q].dist = d;
            n_q++;
        }
    }

    if (d_min > r_cov) {
        glorp_free(q_all);
        return 0; // No node in Q within 2^level
    }

    // Q_{i-1} = { q in Q : dist(p, q) <= 2^level }
    CandNode *q_next = (CandNode *)glorp_malloc((size_t)n_q * sizeof(CandNode));
    int32_t n_next = 0;
    for (int32_t j = 0; j < n_q; j++) {
        if (q_all[j].dist <= r_cov) {
            int32_t cid = q_all[j].node_id;
            if (cid < 0) {
                int32_t parent_nid = -cid - 1;
                cid = ct_ensure_self_child(ct, parent_nid);
            }
            q_next[n_next].node_id = cid;
            q_next[n_next].dist = q_all[j].dist;
            n_next++;
        }
    }

    int inserted = ct_insert_rec(ct, pt_id, p_vec, q_next, n_next, level - 1);
    glorp_free(q_next);
    glorp_free(q_all);

    if (inserted) {
        return 1;
    }

    // Attach pt_id as a child at level-1 of some parent in Q_i with dist <= 2^level
    int32_t best_parent = -1;
    float best_d = 1e30f;
    for (int32_t idx = 0; idx < n_qi; idx++) {
        if (qi[idx].dist <= r_cov && qi[idx].dist < best_d) {
            best_d = qi[idx].dist;
            best_parent = qi[idx].node_id;
        }
    }
    if (best_parent >= 0) {
        ct_ensure_self_child(ct, best_parent);
        int32_t new_node = ct_alloc_node(ct, pt_id, level - 1);
        ct_add_child(ct, best_parent, new_node);
        return 1;
    }
    return 0;
}

void ct_init(CoverTree *ct, const float *points, int32_t num_points) {
    ct->cap_nodes = num_points * 4;
    ct->nodes = (CTNode *)glorp_malloc((size_t)ct->cap_nodes * sizeof(CTNode));
    ct->num_nodes = 0;
    ct->points = points;
    ct->num_points = num_points;
    ct->dist_evals = 0;

    ct->root_id = ct_alloc_node(ct, 0, MAX_LEVEL);

    for (int32_t p = 1; p < num_points; p++) {
        const float *p_vec = points + (size_t)p * DIMS;
        float d0 = metric_dist_simd(p_vec, points);
        ct->dist_evals++;
        CandNode root_cand = { ct->root_id, d0 };
        ct_insert_rec(ct, p, p_vec, &root_cand, 1, MAX_LEVEL);
    }
}

int32_t ct_verify_invariants(const CoverTree *ct) {
    // 1. Check all points 0..num_points-1 appear at least once
    uint8_t *seen = (uint8_t *)glorp_calloc((size_t)ct->num_points, 1);
    for (int32_t i = 0; i < ct->num_nodes; i++) {
        int32_t pt = ct->nodes[i].pt_id;
        seen[pt] = 1;
        // 2. Check covering invariant: every child c of node i has dist <= 2^(i.level)
        float r_cov = level_radius(ct->nodes[i].level);
        int32_t c = ct->nodes[i].first_child;
        while (c != -1) {
            if (ct->nodes[c].level != ct->nodes[i].level - 1) {
                glorp_free(seen);
                return -1;
            }
            float d = metric_dist_simd(
                ct->points + (size_t)pt * DIMS,
                ct->points + (size_t)ct->nodes[c].pt_id * DIMS
            );
            if (d > r_cov + 1e-5f) {
                glorp_free(seen);
                return -2;
            }
            c = ct->nodes[c].next_sibling;
        }
    }
    for (int32_t p = 0; p < ct->num_points; p++) {
        if (!seen[p]) {
            glorp_free(seen);
            return -3;
        }
    }
    glorp_free(seen);

    // 3. Check separation invariant at non-trivial levels [-4..4]: distinct points at level i have dist > 2^i
    int32_t *lvl_pts = (int32_t *)glorp_malloc((size_t)ct->num_points * sizeof(int32_t));
    for (int32_t lvl = -4; lvl <= 4; lvl++) {
        int32_t cnt = 0;
        for (int32_t i = 0; i < ct->num_nodes; i++) {
            if (ct->nodes[i].level == lvl) {
                lvl_pts[cnt++] = ct->nodes[i].pt_id;
            }
        }
        float r_sep = level_radius(lvl);
        for (int32_t a = 0; a < cnt && a < 64; a++) {
            for (int32_t b = a + 1; b < cnt && b < 64; b++) {
                if (lvl_pts[a] == lvl_pts[b]) continue;
                float d = metric_dist_simd(
                    ct->points + (size_t)lvl_pts[a] * DIMS,
                    ct->points + (size_t)lvl_pts[b] * DIMS
                );
                if (d <= r_sep - 1e-5f) {
                    glorp_free(lvl_pts);
                    return -4;
                }
            }
        }
    }
    glorp_free(lvl_pts);
    return 0;
}

static void insert_topk(int32_t pt_id, float dist, int32_t k,
                        int32_t *ids, float *dists, int32_t *count) {
    for (int32_t i = 0; i < *count; i++) {
        if (ids[i] == pt_id) return;
    }
    if (*count < k) {
        int32_t pos = (*count)++;
        while (pos > 0 && (dists[pos - 1] > dist || (dists[pos - 1] == dist && ids[pos - 1] > pt_id))) {
            dists[pos] = dists[pos - 1];
            ids[pos] = ids[pos - 1];
            pos--;
        }
        dists[pos] = dist;
        ids[pos] = pt_id;
    } else if (dist < dists[k - 1] || (dist == dists[k - 1] && pt_id < ids[k - 1])) {
        int32_t pos = k - 1;
        while (pos > 0 && (dists[pos - 1] > dist || (dists[pos - 1] == dist && ids[pos - 1] > pt_id))) {
            dists[pos] = dists[pos - 1];
            ids[pos] = ids[pos - 1];
            pos--;
        }
        dists[pos] = dist;
        ids[pos] = pt_id;
    }
}

int32_t ct_knn(CoverTree *ct, const float *query, int32_t k, int32_t *out_ids, float *out_dists) {
    int32_t top_cnt = 0;
    float d0 = metric_dist_simd(query, ct->points);
    ct->dist_evals++;
    insert_topk(0, d0, k, out_ids, out_dists, &top_cnt);

    int32_t q_cap = 256;
    CandNode *cur = (CandNode *)glorp_malloc((size_t)q_cap * sizeof(CandNode));
    CandNode *next = (CandNode *)glorp_malloc((size_t)q_cap * sizeof(CandNode));
    int32_t n_cur = 1;
    cur[0].node_id = ct->root_id;
    cur[0].dist = d0;

    for (int32_t level = MAX_LEVEL; level > MIN_LEVEL; level--) {
        int32_t n_cand = 0;
        int any_explicit = 0;
        CandNode *cands = (CandNode *)glorp_malloc((size_t)(n_cur * 16 + 16) * sizeof(CandNode));
        int32_t c_cap = n_cur * 16 + 16;

        for (int32_t i = 0; i < n_cur; i++) {
            int32_t nid = cur[i].node_id;
            const CTNode *node = &ct->nodes[nid];
            int has_self = 0;
            int32_t c = node->first_child;
            if (c != -1) any_explicit = 1;
            while (c != -1) {
                float d;
                if (ct->nodes[c].pt_id == node->pt_id) {
                    has_self = 1;
                    d = cur[i].dist;
                } else {
                    d = metric_dist_simd(query, ct->points + (size_t)ct->nodes[c].pt_id * DIMS);
                    ct->dist_evals++;
                    insert_topk(ct->nodes[c].pt_id, d, k, out_ids, out_dists, &top_cnt);
                }
                if (n_cand >= c_cap) {
                    c_cap *= 2;
                    cands = (CandNode *)glorp_realloc(cands, (size_t)c_cap * sizeof(CandNode));
                }
                cands[n_cand].node_id = c;
                cands[n_cand].dist = d;
                n_cand++;
                c = ct->nodes[c].next_sibling;
            }
            if (!has_self) {
                if (n_cand >= c_cap) {
                    c_cap *= 2;
                    cands = (CandNode *)glorp_realloc(cands, (size_t)c_cap * sizeof(CandNode));
                }
                cands[n_cand].node_id = nid;
                cands[n_cand].dist = cur[i].dist;
                n_cand++;
            }
        }

        if (!any_explicit) {
            glorp_free(cands);
            break;
        }

        // Pruning bound: any descendant of node at level-1 is within 2^level of it
        float dk = (top_cnt == k) ? out_dists[k - 1] : 1e30f;
        float bound = dk + level_radius(level);
        if (n_cand > q_cap) {
            q_cap = n_cand;
            next = (CandNode *)glorp_realloc(next, (size_t)q_cap * sizeof(CandNode));
            cur = (CandNode *)glorp_realloc(cur, (size_t)q_cap * sizeof(CandNode));
        }

        int32_t n_next = 0;
        for (int32_t i = 0; i < n_cand; i++) {
            if (cands[i].dist <= bound) {
                next[n_next++] = cands[i];
            }
        }
        glorp_free(cands);

        CandNode *tmp = cur;
        cur = next;
        next = tmp;
        n_cur = n_next;
    }

    glorp_free(cur);
    glorp_free(next);
    return top_cnt;
}
