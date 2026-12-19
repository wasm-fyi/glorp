#include "geodesic.hpp"
#include "glorp_shim.h"

#include <math.h>

namespace {

constexpr float GEODESIC_INF = 1.0e30f;
constexpr uint32_t NO_POS = 0xFFFFFFFFu;

struct MinHeap {
    uint32_t *heap_v;
    float *heap_d;
    uint32_t *pos;
    uint32_t size;

    void reset(uint32_t n) {
        size = 0;
        for (uint32_t i = 0; i < n; ++i) {
            pos[i] = NO_POS;
        }
    }

    void swap_nodes(uint32_t a, uint32_t b) {
        uint32_t va = heap_v[a];
        uint32_t vb = heap_v[b];
        float da = heap_d[a];
        float db = heap_d[b];
        heap_v[a] = vb;
        heap_v[b] = va;
        heap_d[a] = db;
        heap_d[b] = da;
        pos[vb] = a;
        pos[va] = b;
    }

    void sift_up(uint32_t i) {
        while (i > 0) {
            uint32_t p = (i - 1) >> 1;
            if (heap_d[i] < heap_d[p] || (heap_d[i] == heap_d[p] && heap_v[i] < heap_v[p])) {
                swap_nodes(i, p);
                i = p;
            } else {
                break;
            }
        }
    }

    void sift_down(uint32_t i) {
        while (true) {
            uint32_t l = (i << 1) + 1;
            uint32_t r = l + 1;
            uint32_t best = i;
            if (l < size && (heap_d[l] < heap_d[best] || (heap_d[l] == heap_d[best] && heap_v[l] < heap_v[best]))) {
                best = l;
            }
            if (r < size && (heap_d[r] < heap_d[best] || (heap_d[r] == heap_d[best] && heap_v[r] < heap_v[best]))) {
                best = r;
            }
            if (best == i) break;
            swap_nodes(i, best);
            i = best;
        }
    }

    void push_or_decrease(uint32_t v, float d) {
        uint32_t p = pos[v];
        if (p == NO_POS) {
            uint32_t i = size++;
            heap_v[i] = v;
            heap_d[i] = d;
            pos[v] = i;
            sift_up(i);
        } else if (d < heap_d[p]) {
            heap_d[p] = d;
            sift_up(p);
        }
    }

    bool pop_min(uint32_t &out_v, float &out_d) {
        if (size == 0) return false;
        out_v = heap_v[0];
        out_d = heap_d[0];
        pos[out_v] = NO_POS;
        size--;
        if (size > 0) {
            heap_v[0] = heap_v[size];
            heap_d[0] = heap_d[size];
            pos[heap_v[0]] = 0;
            sift_down(0);
        }
        return true;
    }
};

static uint32_t run_dijkstra_from(
    const CsrMeshGraph &mesh,
    uint32_t source,
    float *dist,
    uint32_t *parent,
    MinHeap &heap,
    bool reset_all
) {
    uint32_t n = mesh.vertex_count;
    if (reset_all) {
        for (uint32_t i = 0; i < n; ++i) {
            dist[i] = GEODESIC_INF;
            parent[i] = NO_POS;
        }
    }
    heap.reset(n);
    dist[source] = 0.0f;
    parent[source] = source;
    heap.push_or_decrease(source, 0.0f);

    uint32_t relaxed = 0;
    uint32_t u = 0;
    float du = 0.0f;
    while (heap.pop_min(u, du)) {
        if (du > dist[u]) continue;
        uint32_t begin = mesh.row_ptr[u];
        uint32_t end = mesh.row_ptr[u + 1];
        for (uint32_t e = begin; e < end; ++e) {
            uint32_t v = mesh.col_idx[e];
            float cand = du + mesh.edge_len[e];
            if (cand < dist[v]) {
                dist[v] = cand;
                parent[v] = u;
                heap.push_or_decrease(v, cand);
                relaxed++;
            }
        }
    }
    return relaxed;
}

} // namespace

GeodesicResult solve_geodesic_fps(const CsrMeshGraph &mesh, uint32_t seed_vertex, uint32_t k_landmarks) {
    uint32_t n = mesh.vertex_count;
    float *single_dist = static_cast<float *>(glorp_malloc(n * sizeof(float)));
    float *fps_dist = static_cast<float *>(glorp_malloc(n * sizeof(float)));
    uint32_t *parent = static_cast<uint32_t *>(glorp_malloc(n * sizeof(uint32_t)));
    uint32_t *fps_parent = static_cast<uint32_t *>(glorp_malloc(n * sizeof(uint32_t)));
    uint32_t *landmarks = static_cast<uint32_t *>(glorp_malloc(k_landmarks * sizeof(uint32_t)));

    MinHeap heap{};
    heap.heap_v = static_cast<uint32_t *>(glorp_malloc(n * sizeof(uint32_t)));
    heap.heap_d = static_cast<float *>(glorp_malloc(n * sizeof(float)));
    heap.pos = static_cast<uint32_t *>(glorp_malloc(n * sizeof(uint32_t)));

    uint32_t src = seed_vertex % n;
    uint32_t total_relaxed = run_dijkstra_from(mesh, src, single_dist, parent, heap, true);

    // Check triangle-inequality optimality across all CSR edges on single-source distance field
    uint32_t violations = 0;
    uint32_t farthest = src;
    float max_dist = 0.0f;
    for (uint32_t u = 0; u < n; ++u) {
        float du = single_dist[u];
        if (du < GEODESIC_INF * 0.5f && du > max_dist) {
            max_dist = du;
            farthest = u;
        }
        uint32_t begin = mesh.row_ptr[u];
        uint32_t end = mesh.row_ptr[u + 1];
        for (uint32_t e = begin; e < end; ++e) {
            uint32_t v = mesh.col_idx[e];
            if (single_dist[v] > du + mesh.edge_len[e] + 1.0e-5f) {
                violations++;
            }
        }
    }

    // Reconstruct geodesic path to the farthest vertex
    uint32_t hops = 0;
    float path_len = 0.0f;
    uint32_t cur = farthest;
    while (cur != src && parent[cur] != NO_POS && hops < n) {
        uint32_t p = parent[cur];
        Vec3 a = mesh.vertices[cur];
        Vec3 b = mesh.vertices[p];
        float dx = a.x - b.x;
        float dy = a.y - b.y;
        float dz = a.z - b.z;
        path_len += sqrtf(dx * dx + dy * dy + dz * dz);
        cur = p;
        hops++;
    }

    // Incremental Farthest-Point Sampling (FPS) over geodesic surface metric
    for (uint32_t i = 0; i < n; ++i) {
        fps_dist[i] = single_dist[i];
        fps_parent[i] = parent[i];
    }
    landmarks[0] = src;
    for (uint32_t k = 1; k < k_landmarks; ++k) {
        uint32_t next_lm = 0;
        float best_d = -1.0f;
        for (uint32_t i = 0; i < n; ++i) {
            if (fps_dist[i] < GEODESIC_INF * 0.5f && fps_dist[i] > best_d) {
                best_d = fps_dist[i];
                next_lm = i;
            }
        }
        landmarks[k] = next_lm;
        total_relaxed += run_dijkstra_from(mesh, next_lm, fps_dist, fps_parent, heap, false);
    }

    glorp_free(heap.pos);
    glorp_free(heap.heap_d);
    glorp_free(heap.heap_v);
    glorp_free(fps_parent);
    glorp_free(single_dist);

    GeodesicResult res{};
    res.farthest_vertex = farthest;
    res.relaxed_edges = total_relaxed;
    res.path_hops = hops;
    res.relaxation_violations = violations;
    res.max_distance = max_dist;
    res.path_length = path_len;
    res.distances = fps_dist;
    res.parents = parent;
    res.landmarks = landmarks;
    res.landmark_count = k_landmarks;
    return res;
}
