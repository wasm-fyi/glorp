#include "grasp.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

double dot6_relaxed(const double *a, const double *b) {
    v128_t va0 = wasm_v128_load(&a[0]);
    v128_t vb0 = wasm_v128_load(&b[0]);
    v128_t va1 = wasm_v128_load(&a[2]);
    v128_t vb1 = wasm_v128_load(&b[2]);
    v128_t va2 = wasm_v128_load(&a[4]);
    v128_t vb2 = wasm_v128_load(&b[4]);

    v128_t acc = wasm_f64x2_mul(va0, vb0);
    acc = wasm_f64x2_relaxed_madd(va1, vb1, acc);
    acc = wasm_f64x2_relaxed_madd(va2, vb2, acc);
    return wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
}

double dist_facet_relaxed(const Facet6D *f, const double *p) {
    return dot6_relaxed(f->normal, p) + f->offset;
}

static void sort6_u16(uint16_t a[6]) {
    for (int i = 1; i < 6; i++) {
        uint16_t k = a[i];
        int j = i - 1;
        while (j >= 0 && a[j] > k) {
            a[j + 1] = a[j];
            j--;
        }
        a[j + 1] = k;
    }
}

/* Compute unit normal of hyperplane through 6 vertices in R^6 via 5x6 pivoted Gaussian elim */
static bool compute_facet_normal(Hull6D *h, Facet6D *f) {
    double M[5][6];
    const double *p0 = h->pts[f->verts[0]].v;
    for (int i = 0; i < 5; i++) {
        const double *pi = h->pts[f->verts[i + 1]].v;
        for (int j = 0; j < 6; j++) {
            M[i][j] = pi[j] - p0[j];
        }
    }

    int col_perm[6] = {0, 1, 2, 3, 4, 5};
    for (int row = 0; row < 5; row++) {
        int best_r = row, best_c = row;
        double best_val = 0.0;
        for (int r = row; r < 5; r++) {
            for (int c = row; c < 6; c++) {
                double av = fabs(M[r][c]);
                if (av > best_val) {
                    best_val = av;
                    best_r = r;
                    best_c = c;
                }
            }
        }
        if (best_val < 1e-12) {
            return false;
        }
        if (best_r != row) {
            for (int c = 0; c < 6; c++) {
                double tmp = M[row][c];
                M[row][c] = M[best_r][c];
                M[best_r][c] = tmp;
            }
        }
        if (best_c != row) {
            for (int r = 0; r < 5; r++) {
                double tmp = M[r][row];
                M[r][row] = M[r][best_c];
                M[r][best_c] = tmp;
            }
            int tc = col_perm[row];
            col_perm[row] = col_perm[best_c];
            col_perm[best_c] = tc;
        }
        double piv = M[row][row];
        for (int r = row + 1; r < 5; r++) {
            double factor = M[r][row] / piv;
            M[r][row] = 0.0;
            for (int c = row + 1; c < 6; c++) {
                M[r][c] -= factor * M[row][c];
            }
        }
    }

    double x[6];
    x[5] = 1.0;
    for (int r = 4; r >= 0; r--) {
        double s = 0.0;
        for (int c = r + 1; c < 6; c++) {
            s += M[r][c] * x[c];
        }
        x[r] = -s / M[r][r];
    }

    double n[6];
    for (int i = 0; i < 6; i++) {
        n[col_perm[i]] = x[i];
    }
    double norm2 = dot6_relaxed(n, n);
    if (norm2 < 1e-24) return false;
    double inv_norm = 1.0 / sqrt(norm2);
    for (int i = 0; i < 6; i++) n[i] *= inv_norm;

    double off = -dot6_relaxed(n, p0);
    double d_int = dot6_relaxed(n, h->interior.v) + off;
    if (d_int > 0.0) {
        for (int i = 0; i < 6; i++) n[i] = -n[i];
        off = -off;
    }
    for (int i = 0; i < 6; i++) f->normal[i] = n[i];
    f->offset = off;
    return true;
}

typedef struct {
    uint64_t key;
    int32_t  facet_id;
    int8_t   opp_slot;
    uint8_t  occupied;
} RidgeSlot;

static uint64_t hash_ridge5(const uint16_t r[5]) {
    uint64_t k = 0x9e3779b97f4a7c15ULL;
    for (int i = 0; i < 5; i++) {
        k ^= (uint64_t)r[i] + 0x517cc1b727220a95ULL + (k << 6) + (k >> 2);
    }
    return k;
}

static uint64_t pack_ridge5(const uint16_t r[5]) {
    /* Max MAX_WRENCHES is 64 (6 bits per vertex -> fits easily in 30 bits, use 12 bits each = 60 bits) */
    uint64_t k = 0;
    for (int i = 0; i < 5; i++) {
        k |= ((uint64_t)r[i] & 0xFFFu) << (i * 12);
    }
    return k | (1ULL << 63);
}

static void ridge_table_link(RidgeSlot *ht, Hull6D *h, int32_t fid, int opp_slot) {
    uint16_t r[5];
    int idx = 0;
    for (int i = 0; i < 6; i++) {
        if (i != opp_slot) r[idx++] = h->facets[fid].verts[i];
    }
    uint64_t key = pack_ridge5(r);
    uint32_t mask = RIDGE_HT_CAP - 1;
    uint32_t pos = (uint32_t)(hash_ridge5(r) & mask);
    while (ht[pos].occupied) {
        if (ht[pos].key == key) {
            int32_t other = ht[pos].facet_id;
            int os = ht[pos].opp_slot;
            h->facets[fid].adj[opp_slot] = other;
            h->facets[other].adj[os] = fid;
            ht[pos].occupied = 0;
            ht[pos].key = 0;
            return;
        }
        pos = (pos + 1) & mask;
    }
    ht[pos].key = key;
    ht[pos].facet_id = fid;
    ht[pos].opp_slot = (int8_t)opp_slot;
    ht[pos].occupied = 1;
}

static inline void assign_one_point(Hull6D *h, const int32_t *new_fids, int32_t nf_count, int32_t pid) {
    const double *p = h->pts[pid].v;
    int32_t best_f = -1;
    double best_d = 1e-10;
    for (int32_t i = 0; i < nf_count; i++) {
        int32_t fid = new_fids[i];
        Facet6D *f = &h->facets[fid];
        if (!f->active) continue;
        double d = dist_facet_relaxed(f, p);
        if (d > best_d) {
            best_d = d;
            best_f = fid;
        }
    }
    if (best_f >= 0) {
        Facet6D *f = &h->facets[best_f];
        int32_t k = f->conflict_count;
        if (k < MAX_WRENCHES) {
            f->conflict_pts[k] = pid;
            f->conflict_dists[k] = best_d;
            f->conflict_count = k + 1;
            if (best_d > f->furthest_dist) {
                f->furthest_dist = best_d;
                f->furthest_idx = pid;
            }
        }
    }
}

/* Mutually tail-recursive conflict point assignment across active facets */
__attribute__((noinline)) static void assign_points_odd(Hull6D *h, const int32_t *new_fids, int32_t nf_count,
                                                        const int32_t *cand_pts, int32_t c_idx, int32_t c_len);

__attribute__((noinline)) static void assign_points_tail(Hull6D *h, const int32_t *new_fids, int32_t nf_count,
                                                         const int32_t *cand_pts, int32_t c_idx, int32_t c_len) {
    if (c_idx >= c_len) return;
    assign_one_point(h, new_fids, nf_count, cand_pts[c_idx]);
    __attribute__((musttail))
    return assign_points_odd(h, new_fids, nf_count, cand_pts, c_idx + 1, c_len);
}

__attribute__((noinline)) static void assign_points_odd(Hull6D *h, const int32_t *new_fids, int32_t nf_count,
                                                        const int32_t *cand_pts, int32_t c_idx, int32_t c_len) {
    if (c_idx >= c_len) return;
    assign_one_point(h, new_fids, nf_count, cand_pts[c_idx]);
    __attribute__((musttail))
    return assign_points_tail(h, new_fids, nf_count, cand_pts, c_idx + 1, c_len);
}

/* Tail-recursive BFS expansion of visible facets from apex */
static void collect_visible_tail(Hull6D *h, const double *apex,
                                 int32_t *queue, int32_t q_head, int32_t *q_tail) {
    if (q_head >= *q_tail) return;
    int32_t fid = queue[q_head];
    Facet6D *f = &h->facets[fid];
    for (int k = 0; k < 6; k++) {
        int32_t nb = f->adj[k];
        if (nb < 0) continue;
        Facet6D *nf = &h->facets[nb];
        if (!nf->active || nf->visited) continue;
        nf->visited = 1;
        if (dist_facet_relaxed(nf, apex) > 1e-10) {
            nf->visible = 1;
            queue[(*q_tail)++] = nb;
        }
    }
    __attribute__((musttail))
    return collect_visible_tail(h, apex, queue, q_head + 1, q_tail);
}

static bool build_initial_simplex(Hull6D *h, uint16_t simp[7]) {
    int32_t n = h->num_pts;
    if (n < 7) return false;

    /* Pick p0 = min x[0] */
    int32_t p0 = 0;
    for (int32_t i = 1; i < n; i++) {
        if (h->pts[i].v[0] < h->pts[p0].v[0]) p0 = i;
    }
    simp[0] = (uint16_t)p0;

    uint8_t used[MAX_WRENCHES];
    memset(used, 0, sizeof(used));
    used[p0] = 1;

    double basis[6][6];
    for (int k = 1; k < 7; k++) {
        int32_t best_i = -1;
        double best_dist2 = -1.0;
        double best_orth[6];

        for (int32_t i = 0; i < n; i++) {
            if (used[i]) continue;
            double diff[6];
            for (int d = 0; d < 6; d++) {
                diff[d] = h->pts[i].v[d] - h->pts[p0].v[d];
            }
            for (int b = 0; b < k - 1; b++) {
                double proj = dot6_relaxed(diff, basis[b]);
                for (int d = 0; d < 6; d++) diff[d] -= proj * basis[b][d];
            }
            double dist2 = dot6_relaxed(diff, diff);
            if (dist2 > best_dist2) {
                best_dist2 = dist2;
                best_i = i;
                for (int d = 0; d < 6; d++) best_orth[d] = diff[d];
            }
        }
        if (best_i < 0 || best_dist2 < 1e-14) return false;
        simp[k] = (uint16_t)best_i;
        used[best_i] = 1;
        if (k < 6) {
            double inv = 1.0 / sqrt(best_dist2);
            for (int d = 0; d < 6; d++) basis[k - 1][d] = best_orth[d] * inv;
        }
    }

    for (int d = 0; d < 6; d++) {
        double s = 0.0;
        for (int k = 0; k < 7; k++) s += h->pts[simp[k]].v[d];
        h->interior.v[d] = s / 7.0;
    }
    return true;
}

bool hull6d_build(Hull6D *h, const Vec6 *points, int32_t count) {
    if (count < 7 || count > MAX_WRENCHES) return false;
    h->num_pts = count;
    for (int32_t i = 0; i < count; i++) h->pts[i] = points[i];
    h->num_facets = 0;
    h->active_facets = 0;

    uint16_t simp[7];
    if (!build_initial_simplex(h, simp)) return false;

    uint8_t in_simp[MAX_WRENCHES];
    memset(in_simp, 0, sizeof(in_simp));
    for (int k = 0; k < 7; k++) in_simp[simp[k]] = 1;

    RidgeSlot *ht = (RidgeSlot *)glorp_calloc(RIDGE_HT_CAP, sizeof(RidgeSlot));
    if (!ht) return false;

    int32_t init_fids[7];
    for (int omit = 0; omit < 7; omit++) {
        int32_t fid = h->num_facets++;
        Facet6D *f = &h->facets[fid];
        memset(f, 0, sizeof(*f));
        int idx = 0;
        for (int k = 0; k < 7; k++) {
            if (k != omit) f->verts[idx++] = simp[k];
        }
        sort6_u16(f->verts);
        for (int k = 0; k < 6; k++) f->adj[k] = -1;
        f->active = 1;
        f->furthest_idx = -1;
        f->furthest_dist = 0.0;
        if (!compute_facet_normal(h, f)) {
            glorp_free(ht);
            return false;
        }
        h->active_facets++;
        init_fids[omit] = fid;
        for (int k = 0; k < 6; k++) {
            ridge_table_link(ht, h, fid, k);
        }
    }

    int32_t cand_pts[MAX_WRENCHES];
    int32_t c_len = 0;
    for (int32_t i = 0; i < count; i++) {
        if (!in_simp[i]) cand_pts[c_len++] = i;
    }
    assign_points_tail(h, init_fids, 7, cand_pts, 0, c_len);

    int32_t *vis_queue = (int32_t *)glorp_malloc(MAX_FACETS * sizeof(int32_t));
    int32_t *new_fids = (int32_t *)glorp_malloc(MAX_FACETS * sizeof(int32_t));
    uint8_t *pt_seen = (uint8_t *)glorp_malloc(MAX_WRENCHES);
    if (!vis_queue || !new_fids || !pt_seen) {
        glorp_free(pt_seen);
        glorp_free(new_fids);
        glorp_free(vis_queue);
        glorp_free(ht);
        return false;
    }

    while (h->num_facets < MAX_FACETS - 64) {
        int32_t seed = -1;
        double max_d = 1e-9;
        for (int32_t f = 0; f < h->num_facets; f++) {
            if (h->facets[f].active && h->facets[f].conflict_count > 0 &&
                h->facets[f].furthest_dist > max_d) {
                max_d = h->facets[f].furthest_dist;
                seed = f;
            }
        }
        if (seed < 0) break;

        int32_t apex = h->facets[seed].furthest_idx;
        const double *apex_p = h->pts[apex].v;

        int32_t q_tail = 0;
        h->facets[seed].visited = 1;
        h->facets[seed].visible = 1;
        vis_queue[q_tail++] = seed;
        collect_visible_tail(h, apex_p, vis_queue, 0, &q_tail);

        /* Collect horizon ridges and conflict points from visible facets */
        memset(pt_seen, 0, MAX_WRENCHES);
        pt_seen[apex] = 1;
        int32_t reassign_len = 0;
        int32_t nf_count = 0;

        for (int32_t vi = 0; vi < q_tail; vi++) {
            int32_t vfid = vis_queue[vi];
            Facet6D *vf = &h->facets[vfid];
            for (int c = 0; c < vf->conflict_count; c++) {
                int32_t p = vf->conflict_pts[c];
                if (!pt_seen[p]) {
                    pt_seen[p] = 1;
                    cand_pts[reassign_len++] = p;
                }
            }
            for (int k = 0; k < 6; k++) {
                int32_t nb = vf->adj[k];
                if (nb < 0) continue;
                Facet6D *nbf = &h->facets[nb];
                nbf->visited = 0;
                if (!nbf->active || nbf->visible) continue;

                /* Horizon ridge: 5 vertices of vf excluding vf->verts[k], plus apex */
                if (h->num_facets >= MAX_FACETS) break;
                int32_t nfid = h->num_facets++;
                Facet6D *nf = &h->facets[nfid];
                memset(nf, 0, sizeof(*nf));
                int idx = 0;
                for (int j = 0; j < 6; j++) {
                    if (j != k) nf->verts[idx++] = vf->verts[j];
                }
                nf->verts[5] = (uint16_t)apex;
                sort6_u16(nf->verts);
                for (int j = 0; j < 6; j++) nf->adj[j] = -1;
                nf->active = 1;
                nf->furthest_idx = -1;
                nf->furthest_dist = 0.0;

                if (!compute_facet_normal(h, nf)) {
                    nf->active = 0;
                    continue;
                }
                h->active_facets++;
                new_fids[nf_count++] = nfid;

                /* Link across the horizon ridge to nbf */
                int apex_slot = -1;
                for (int j = 0; j < 6; j++) {
                    if (nf->verts[j] == (uint16_t)apex) {
                        apex_slot = j;
                        break;
                    }
                }
                int nb_opp = -1;
                for (int j = 0; j < 6; j++) {
                    if (nbf->adj[j] == vfid) {
                        nb_opp = j;
                        break;
                    }
                }
                if (apex_slot >= 0 && nb_opp >= 0) {
                    nf->adj[apex_slot] = nb;
                    nbf->adj[nb_opp] = nfid;
                }
                for (int j = 0; j < 6; j++) {
                    if (j != apex_slot) ridge_table_link(ht, h, nfid, j);
                }
            }
        }

        /* Clear remaining visited flags & deactivate visible facets */
        for (int32_t vi = 0; vi < q_tail; vi++) {
            Facet6D *vf = &h->facets[vis_queue[vi]];
            vf->active = 0;
            vf->visible = 0;
            vf->visited = 0;
            h->active_facets--;
        }

        /* Reassign displaced conflict points to new cone facets */
        assign_points_tail(h, new_fids, nf_count, cand_pts, 0, reassign_len);
    }

    glorp_free(pt_seen);
    glorp_free(new_fids);
    glorp_free(vis_queue);
    glorp_free(ht);
    return true;
}
