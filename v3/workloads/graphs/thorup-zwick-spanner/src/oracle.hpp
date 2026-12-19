#ifndef TZ_ORACLE_HPP
#define TZ_ORACLE_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" {
int32_t tz_guard_query(int32_t u, int32_t v, int32_t n, int32_t d);
}

struct Edge {
    int32_t u;
    int32_t v;
    int32_t w;
};

struct AdjEdge {
    int32_t to;
    int32_t w;
    int32_t eid;
};

struct GraphCSR {
    int32_t n;
    int32_t m;
    const Edge *raw_edges;
    int32_t *head;
    AdjEdge *adj;
};

struct BunchSlot {
    uint64_t key; // ((uint64_t)v << 32) | (uint32_t)w, UINT64_MAX = empty
    int32_t dist;
};

class TZOracle {
public:
    void build(const GraphCSR &g, int32_t k, uint64_t seed);
    int32_t query(int32_t u, int32_t v) const;
    bool lookup_bunch(int32_t v, int32_t w, int32_t *out_d) const;

    int32_t k() const { return k_; }
    int32_t bunch_entries() const { return bunch_count_; }
    int32_t spanner_edge_count() const { return spanner_edges_; }
    const uint8_t *spanner_mask() const { return spanner_edge_mask_; }

private:
    void insert_bunch(int32_t v, int32_t w, int32_t d);

    int32_t n_ = 0;
    int32_t k_ = 0;
    int32_t *p_ = nullptr;     // [k * n]
    int32_t *delta_ = nullptr; // [(k+1) * n]
    BunchSlot *table_ = nullptr;
    uint32_t table_mask_ = 0;
    int32_t bunch_count_ = 0;
    uint8_t *spanner_edge_mask_ = nullptr;
    int32_t spanner_edges_ = 0;
};

GraphCSR build_csr(int32_t n, const Edge *edges, int32_t m);
void single_source_dijkstra(const GraphCSR &g, int32_t src, const uint8_t *edge_mask, int32_t *out_dist);
uint64_t evaluate_oracle_and_spanner(const GraphCSR &g, int32_t k, uint64_t seed, bool audit_exact);

#endif
