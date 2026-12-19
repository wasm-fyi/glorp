#include "fmm.h"

#define FMM_FAR   0
#define FMM_TRIAL 1
#define FMM_KNOWN 2

typedef struct {
    int32_t *heap;
    int32_t *heap_pos;
    int32_t size;
    const float *dist;
} MinHeap;

static void heap_swap(MinHeap *h, int32_t i, int32_t j) {
    int32_t vi = h->heap[i];
    int32_t vj = h->heap[j];
    h->heap[i] = vj;
    h->heap[j] = vi;
    h->heap_pos[vj] = i;
    h->heap_pos[vi] = j;
}

static void heap_sift_up(MinHeap *h, int32_t idx) {
    while (idx > 0) {
        int32_t par = (idx - 1) >> 1;
        if (h->dist[h->heap[idx]] < h->dist[h->heap[par]]) {
            heap_swap(h, idx, par);
            idx = par;
        } else {
            break;
        }
    }
}

static void heap_sift_down(MinHeap *h, int32_t idx) {
    while (1) {
        int32_t left = (idx << 1) + 1;
        int32_t right = left + 1;
        int32_t smallest = idx;
        if (left < h->size && h->dist[h->heap[left]] < h->dist[h->heap[smallest]]) {
            smallest = left;
        }
        if (right < h->size && h->dist[h->heap[right]] < h->dist[h->heap[smallest]]) {
            smallest = right;
        }
        if (smallest != idx) {
            heap_swap(h, idx, smallest);
            idx = smallest;
        } else {
            break;
        }
    }
}

static void heap_push_or_decrease(MinHeap *h, int32_t vid) {
    int32_t pos = h->heap_pos[vid];
    if (pos < 0) {
        pos = h->size++;
        h->heap[pos] = vid;
        h->heap_pos[vid] = pos;
    }
    heap_sift_up(h, pos);
}

static int32_t heap_pop(MinHeap *h) {
    int32_t top = h->heap[0];
    h->heap_pos[top] = -1;
    h->size--;
    if (h->size > 0) {
        h->heap[0] = h->heap[h->size];
        h->heap_pos[h->heap[0]] = 0;
        heap_sift_down(h, 0);
    }
    return top;
}

/* Solve Kimmel-Sethian quadratic Eikonal update on an acute virtual stencil */
static float solve_acute_stencil(AcuteStencil st, float ta, float tb) {
    if (!st.valid) return 1.0e30f;

    float a = st.len_a; /* |C - B| */
    float b = st.len_b; /* |C - A| */
    float t1 = ta;
    float t2 = tb;
    if (t1 > t2) {
        float tmp_t = t1; t1 = t2; t2 = tmp_t;
        float tmp_l = b; b = a; a = tmp_l;
    }
    if (t1 > 1.0e20f) return 1.0e30f;
    if (t2 > 1.0e20f) return t1 + b;

    float u = t2 - t1;
    float cos_t = st.cos_theta;
    float sin_t = st.sin_theta;

    /* (a^2 + b^2 - 2ab cos_t) t^2 - 2 b u (b - a cos_t) t + b^2 (u^2 - a^2 sin^2 t) = 0 */
    float aq = a * a + b * b - 2.0f * a * b * cos_t;
    float bq = -2.0f * b * u * (b - a * cos_t);
    float cq = b * b * (u * u - a * a * sin_t * sin_t);

    float disc = bq * bq - 4.0f * aq * cq;
    if (aq > 1.0e-12f && disc >= 0.0f) {
        float t = (-bq + sqrtf(disc)) / (2.0f * aq);
        if (t > u) {
            float w1 = a * a * t - a * b * cos_t * (t - u);
            float w2 = b * b * (t - u) - a * b * cos_t * t;
            if (w1 >= -1.0e-5f && w2 >= -1.0e-5f) {
                return t1 + t;
            }
        }
    }

    float d1 = t1 + b;
    float d2 = t2 + a;
    return (d1 < d2) ? d1 : d2;
}

FmmResult run_fast_marching(const TriMesh *m, const int32_t *sources, int32_t num_sources) {
    int32_t nv = m->num_verts;
    float *dist = (float *)glorp_malloc((size_t)nv * sizeof(float));
    int32_t *source_id = (int32_t *)glorp_malloc((size_t)nv * sizeof(int32_t));
    uint8_t *state = (uint8_t *)glorp_malloc((size_t)nv * sizeof(uint8_t));

    MinHeap heap;
    heap.heap = (int32_t *)glorp_malloc((size_t)nv * sizeof(int32_t));
    heap.heap_pos = (int32_t *)glorp_malloc((size_t)nv * sizeof(int32_t));
    heap.size = 0;
    heap.dist = dist;

    for (int32_t i = 0; i < nv; i++) {
        dist[i] = 1.0e30f;
        source_id[i] = -1;
        state[i] = FMM_FAR;
        heap.heap_pos[i] = -1;
    }

    for (int32_t s = 0; s < num_sources; s++) {
        int32_t vid = sources[s];
        dist[vid] = 0.0f;
        source_id[vid] = s;
        state[vid] = FMM_TRIAL;
        heap_push_or_decrease(&heap, vid);
    }

    uint32_t unfolded_updates = 0;
    uint32_t direct_updates = 0;
    uint32_t causal_violations = 0;
    float last_popped = -1.0f;

    while (heap.size > 0) {
        int32_t u = heap_pop(&heap);
        float du = dist[u];
        if (du + 1.0e-5f < last_popped) {
            causal_violations++;
        }
        if (du > last_popped) last_popped = du;
        state[u] = FMM_KNOWN;
        fmm_mem_store_vertex(u, du, last_popped, source_id[u]);

        int32_t start = m->v_tri_off[u];
        int32_t end = m->v_tri_off[u + 1];
        for (int32_t idx = start; idx < end; idx++) {
            int32_t ti = m->v_tri_list[idx];
            const Tri *tri = &m->tris[ti];

            /* Update each non-KNOWN vertex c in incident triangle ti */
            for (int32_t k = 0; k < 3; k++) {
                int32_t vc = tri->v[k];
                if (state[vc] == FMM_KNOWN) continue;

                UnfoldResult ur = unfold_obtuse_corner(m, ti, k);
                if (ur.unfolded_hops > 0) unfolded_updates++;
                else direct_updates++;

                float best = dist[vc];
                int32_t best_src = source_id[vc];

                /* Always include direct 1D edge updates along incident triangle edges */
                int32_t va0 = tri->v[(k + 1) % 3];
                int32_t vb0 = tri->v[(k + 2) % 3];
                float d_e0 = dist[va0] + vec3_dist(m->pos[vc], m->pos[va0]);
                if (d_e0 < best) { best = d_e0; best_src = source_id[va0]; }
                float d_e1 = dist[vb0] + vec3_dist(m->pos[vc], m->pos[vb0]);
                if (d_e1 < best) { best = d_e1; best_src = source_id[vb0]; }

                for (int32_t si = 0; si < ur.count; si++) {
                    AcuteStencil st = ur.st[si];
                    float cand = solve_acute_stencil(st, dist[st.va], dist[st.vb]);
                    if (cand < best) {
                        best = cand;
                        int32_t s_pick = (dist[st.va] <= dist[st.vb]) ? source_id[st.va] : source_id[st.vb];
                        if (s_pick >= 0) best_src = s_pick;
                    }
                }
                if (best < dist[vc]) {
                    dist[vc] = best;
                    source_id[vc] = best_src;
                    state[vc] = FMM_TRIAL;
                    heap_push_or_decrease(&heap, vc);
                }
            }
        }
    }

    /* Verify discrete 1-Lipschitz triangle-inequality property across all edges */
    uint32_t lipschitz_violations = 0;
    for (int32_t ti = 0; ti < m->num_tris; ti++) {
        const Tri *t = &m->tris[ti];
        for (int32_t k = 0; k < 3; k++) {
            int32_t u = t->v[k];
            int32_t v = t->v[(k + 1) % 3];
            float elen = vec3_dist(m->pos[u], m->pos[v]);
            float diff = fabsf(dist[u] - dist[v]);
            if (diff > elen + 5.0e-3f) {
                lipschitz_violations++;
            }
        }
    }

    /* SIMD summary of geodesic distances */
    float max_d = 0.0f;
    double sum_d = 0.0;
    v128_t vmax = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= nv; i += 4) {
        v128_t v = wasm_v128_load(&dist[i]);
        vmax = wasm_f32x4_max(vmax, v);
        sum_d += (double)(dist[i] + dist[i + 1] + dist[i + 2] + dist[i + 3]);
    }
    for (int32_t lane = 0; lane < 4; lane++) {
        float x = ((float *)&vmax)[lane];
        if (x > max_d) max_d = x;
    }
    for (; i < nv; i++) {
        if (dist[i] > max_d) max_d = dist[i];
        sum_d += (double)dist[i];
    }

    glorp_free(state);
    glorp_free(heap.heap);
    glorp_free(heap.heap_pos);

    return (FmmResult){
        dist,
        source_id,
        unfolded_updates,
        direct_updates,
        causal_violations,
        lipschitz_violations,
        max_d,
        (float)(sum_d / (double)nv),
    };
}
