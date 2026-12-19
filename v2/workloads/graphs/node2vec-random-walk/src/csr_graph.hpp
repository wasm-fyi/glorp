#pragma once

#include <stdint.h>
#include <stddef.h>

struct EdgeEntry {
    uint32_t u;
    uint32_t v;
    float w;
};

class NeighborHashTable {
public:
    NeighborHashTable() = default;
    void build(uint32_t num_edges, const uint32_t *src_u, const uint32_t *dst_v);
    bool has_edge(uint32_t u, uint32_t v) const;

private:
    uint64_t *keys_ = nullptr;
    uint32_t mask_ = 0;

    static inline uint64_t pack_key(uint32_t u, uint32_t v) {
        return ((uint64_t)(u + 1u) << 32) | (uint64_t)(v + 1u);
    }
    static inline uint32_t hash_key(uint64_t k) {
        k ^= k >> 33;
        k *= 0xff51afd7ed558ccdULL;
        k ^= k >> 33;
        return (uint32_t)k;
    }
};

struct CsrGraph {
    uint32_t num_nodes = 0;
    uint32_t num_edges = 0;
    uint32_t *offsets = nullptr;
    uint32_t *dst = nullptr;
    float *weights = nullptr;
    NeighborHashTable edge_lookup;

    uint32_t degree(uint32_t u) const {
        return offsets[u + 1] - offsets[u];
    }
};

CsrGraph *build_csr_from_edges(uint32_t num_nodes, const EdgeEntry *edges, uint32_t num_edges);
CsrGraph *gen_sbm_graph(uint32_t num_nodes, uint32_t num_blocks, uint64_t seed);
CsrGraph *gen_ba_graph(uint32_t num_nodes, uint32_t m_attach, uint64_t seed);
CsrGraph *gen_watts_strogatz_graph(uint32_t num_nodes, uint32_t half_k, uint32_t rewire_permille, uint64_t seed);
