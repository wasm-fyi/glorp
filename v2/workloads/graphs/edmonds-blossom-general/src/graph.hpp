#pragma once

#include <stdint.h>

struct EdgePair {
    int32_t u;
    int32_t v;
};

struct CsrGraph {
    int32_t num_vertices = 0;
    int32_t num_edges = 0;       // undirected edges
    int32_t* offsets = nullptr;  // size num_vertices + 1
    int32_t* adj = nullptr;      // size 2 * num_edges (sorted per vertex)

    bool has_edge(int32_t u, int32_t v) const;
};

class GraphBuilder {
public:
    explicit GraphBuilder(int32_t n, int32_t capacity_hint = 1024);
    void add_edge(int32_t u, int32_t v);
    CsrGraph build() const;

private:
    int32_t n_;
    int32_t count_;
    int32_t cap_;
    EdgePair* edges_;
};

// Graph family generators designed to exercise deep nested odd-cycle blossoms
CsrGraph gen_petersen_10();
CsrGraph gen_petersen_chain(int32_t num_blocks, int32_t ring_n, int32_t step_k, uint64_t seed);
CsrGraph gen_nested_blossom_tower(int32_t levels, int32_t odd_cycle_len, uint64_t seed);
CsrGraph gen_triangulated_mesh_with_holes(int32_t rows, int32_t cols, uint64_t seed);
CsrGraph gen_erdos_renyi_critical(int32_t n, uint32_t avg_deg_x10, uint64_t seed);
CsrGraph gen_odd_clique_ring(int32_t num_cliques, int32_t clique_size, uint64_t seed);
CsrGraph gen_scale_free_triadic(int32_t n, int32_t m_attach, uint64_t seed);
