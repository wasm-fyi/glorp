#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "graph.h"

static void hash_result(XXH64_state_t *h, const DisjointPairResult *res) {
    XXH64_update(h, &res->total_cost, sizeof(res->total_cost));
    XXH64_update(h, &res->p1_cost, sizeof(res->p1_cost));
    XXH64_update(h, &res->len1, sizeof(res->len1));
    XXH64_update(h, &res->len2, sizeof(res->len2));
    if (res->edges1 && res->len1 > 0) {
        XXH64_update(h, res->edges1, (size_t)res->len1 * sizeof(int32_t));
    }
    if (res->edges2 && res->len2 > 0) {
        XXH64_update(h, res->edges2, (size_t)res->len2 * sizeof(int32_t));
    }
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t *hash = XXH64_createState();
    XXH64_reset(hash, 0x5355555242414C4CULL);

    // 1. Known-answer trap diamond check: exact optimum = 22 vs greedy = 103
    Graph *trap = build_trap_diamond();
    DisjointPairResult trap_edge = suurballe_edge_disjoint(trap, 0, 3);
    if (!trap_edge.verified || trap_edge.total_cost != 22 || trap_edge.greedy_two_cost != 103) {
        return 0xDEAD9001ULL;
    }
    DisjointPairResult trap_vert = suurballe_vertex_disjoint(trap, 0, 3);
    if (!trap_vert.verified || trap_vert.total_cost != 22) {
        return 0xDEAD9002ULL;
    }
    hash_result(hash, &trap_edge);
    hash_result(hash, &trap_vert);

    // 2. Layered meshes (edge-disjoint & vertex-disjoint)
    for (int32_t c = 0; c < 4; c++) {
        uint64_t seed = 0x1020304050607000ULL ^ ((uint64_t)c * 0x9E3779B97F4A7C15ULL);
        Graph *mesh = build_layered_mesh(6 + c * 2, 5 + c, seed);
        DisjointPairResult r_edge = suurballe_edge_disjoint(mesh, 0, mesh->n - 1);
        if (!r_edge.verified || r_edge.total_cost < 2 * r_edge.p1_cost) {
            return 0xDEAD9100ULL | (uint64_t)c;
        }
        DisjointPairResult r_vert = suurballe_vertex_disjoint(mesh, 0, mesh->n - 1);
        if (!r_vert.verified || r_vert.total_cost < r_edge.total_cost) {
            return 0xDEAD9110ULL | (uint64_t)c;
        }
        hash_result(hash, &r_edge);
        hash_result(hash, &r_vert);
    }

    // 3. Clos / Fat-Tree datacenter fabric multi-pair queries
    Graph *ft = build_fattree_core(6, 0xFA774EE000000001ULL);
    for (int32_t q = 0; q < 6; q++) {
        int32_t s = (q * 2) % 12;
        int32_t t = (s + 5) % 12;
        DisjointPairResult r_edge = suurballe_edge_disjoint(ft, s, t);
        DisjointPairResult r_vert = suurballe_vertex_disjoint(ft, s, t);
        if (!r_edge.verified || !r_vert.verified || r_vert.total_cost < r_edge.total_cost) {
            return 0xDEAD9200ULL | (uint64_t)q;
        }
        hash_result(hash, &r_edge);
        hash_result(hash, &r_vert);
    }

    // 4. Random 2-connected WAN graphs (up to 128 nodes)
    for (int32_t w = 0; w < 3; w++) {
        int32_t n = 48 + w * 40; // 48, 88, 128
        Graph *wan = build_random_wan(n, n * 3, 0x57414E0000000001ULL + (uint64_t)w);
        for (int32_t q = 0; q < 4; q++) {
            int32_t s = (q * 11) % n;
            int32_t t = (s + n / 2) % n;
            DisjointPairResult r_edge = suurballe_edge_disjoint(wan, s, t);
            DisjointPairResult r_vert = suurballe_vertex_disjoint(wan, s, t);
            if (!r_edge.verified || !r_vert.verified || r_vert.total_cost < r_edge.total_cost) {
                return 0xDEAD9300ULL | (uint64_t)(w * 16 + q);
            }
            hash_result(hash, &r_edge);
            hash_result(hash, &r_vert);
        }
    }

    return XXH64_digest(hash);
}
