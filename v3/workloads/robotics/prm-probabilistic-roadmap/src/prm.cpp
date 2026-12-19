#include "prm.hpp"
#include "glorp_shim.h"

namespace prm {

static int32_t uf_find(int32_t *parent, int32_t x) {
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

static void uf_unite(int32_t *parent, int32_t a, int32_t b) {
    int32_t ra = uf_find(parent, a);
    int32_t rb = uf_find(parent, b);
    if (ra != rb) parent[rb] = ra;
}

static void add_undirected_edge(Roadmap &rm, int32_t u, int32_t v, float cost) {
    if (rm.n_edges + 2 > MAX_EDGES) return;
    int32_t e0 = rm.n_edges++;
    rm.edges[e0] = {v, cost, rm.head[u]};
    rm.head[u] = e0;

    int32_t e1 = rm.n_edges++;
    rm.edges[e1] = {u, cost, rm.head[v]};
    rm.head[v] = e1;

    uf_unite(rm.uf_parent, u, v);
    gc_prm_add_edge(u, v, cost);
}

static bool has_edge(const Roadmap &rm, int32_t u, int32_t v) {
    for (int32_t e = rm.head[u]; e != -1; e = rm.edges[e].next) {
        if (rm.edges[e].to == v) return true;
    }
    return false;
}

void build_prm_roadmap(Roadmap &rm, int32_t target_milestones) {
    init_industrial_cell(rm.cell);
    rm.n_nodes = 0;
    rm.n_edges = 0;
    for (int32_t i = 0; i < MAX_NODES; i++) {
        rm.head[i] = -1;
        rm.uf_parent[i] = i;
    }

    /* Sample valid collision-free milestones via Halton sequence + local bridge sampling */
    int32_t sample_idx = 0;
    uint64_t rng = 0x50524D4602ULL;
    while (rm.n_nodes < target_milestones && sample_idx < 4000) {
        Config c{};
        halton_config(rm.cell, sample_idx++, c);
        if (is_config_valid(rm.cell, c)) {
            rm.nodes[rm.n_nodes++] = c;
        } else {
            /* Bridge test: sample nearby perturbation to capture narrow passages */
            Config c2{};
            for (int d = 0; d < DOF; d++) {
                float u = (float)(glorp_splitmix64(&rng) & 0xffffu) / 65535.0f;
                c2.q[d] = c.q[d] + (u - 0.5f) * 0.55f;
            }
            Config mid{};
            for (int d = 0; d < DOF; d++) mid.q[d] = 0.5f * (c.q[d] + c2.q[d]);
            if (!is_config_valid(rm.cell, c2) && is_config_valid(rm.cell, mid)) {
                rm.nodes[rm.n_nodes++] = mid;
            }
        }
    }

    gc_prm_upload_nodes(rm.nodes, rm.n_nodes);

    /* Connect each milestone to its k-nearest visible neighbors */
    int32_t knn_idx[MAX_K];
    float knn_dist[MAX_K];
    for (int32_t i = 0; i < rm.n_nodes; i++) {
        int32_t found_k = 0;
        for (int32_t j = 0; j < rm.n_nodes; j++) {
            if (i == j) continue;
            float d = config_distance(rm.cell, rm.nodes[i], rm.nodes[j]);
            if (d > 4.2f) continue;
            if (found_k < MAX_K) {
                knn_idx[found_k] = j;
                knn_dist[found_k] = d;
                found_k++;
                /* insertion sort maintain ascending */
                int32_t m = found_k - 1;
                while (m > 0 && knn_dist[m] < knn_dist[m - 1]) {
                    float td = knn_dist[m]; knn_dist[m] = knn_dist[m - 1]; knn_dist[m - 1] = td;
                    int32_t ti = knn_idx[m]; knn_idx[m] = knn_idx[m - 1]; knn_idx[m - 1] = ti;
                    m--;
                }
            } else if (d < knn_dist[MAX_K - 1]) {
                knn_idx[MAX_K - 1] = j;
                knn_dist[MAX_K - 1] = d;
                int32_t m = MAX_K - 1;
                while (m > 0 && knn_dist[m] < knn_dist[m - 1]) {
                    float td = knn_dist[m]; knn_dist[m] = knn_dist[m - 1]; knn_dist[m - 1] = td;
                    int32_t ti = knn_idx[m]; knn_idx[m] = knn_idx[m - 1]; knn_idx[m - 1] = ti;
                    m--;
                }
            }
        }

        for (int32_t m = 0; m < found_k; m++) {
            int32_t j = knn_idx[m];
            if (has_edge(rm, i, j)) continue;
            if (is_edge_valid(rm.cell, rm.nodes[i], rm.nodes[j], 0.14f)) {
                add_undirected_edge(rm, i, j, knn_dist[m]);
            }
        }
    }
}

} // namespace prm
