#include "csr_graph.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

void NeighborHashTable::build(uint32_t num_edges, const uint32_t *src_u, const uint32_t *dst_v) {
    uint32_t cap = 64;
    while (cap < num_edges * 2u) cap <<= 1;
    mask_ = cap - 1u;
    keys_ = static_cast<uint64_t *>(glorp_calloc(cap, sizeof(uint64_t)));

    for (uint32_t i = 0; i < num_edges; i++) {
        uint64_t k = pack_key(src_u[i], dst_v[i]);
        uint32_t idx = hash_key(k) & mask_;
        while (keys_[idx] != 0 && keys_[idx] != k) {
            idx = (idx + 1u) & mask_;
        }
        keys_[idx] = k;
    }
}

bool NeighborHashTable::has_edge(uint32_t u, uint32_t v) const {
    uint64_t k = pack_key(u, v);
    uint32_t idx = hash_key(k) & mask_;
    while (true) {
        uint64_t cur = keys_[idx];
        if (cur == 0) return false;
        if (cur == k) return true;
        idx = (idx + 1u) & mask_;
    }
}

CsrGraph *build_csr_from_edges(uint32_t num_nodes, const EdgeEntry *edges, uint32_t num_edges) {
    auto *g = new CsrGraph();
    g->num_nodes = num_nodes;
    g->num_edges = num_edges;
    g->offsets = static_cast<uint32_t *>(glorp_calloc(num_nodes + 1u, sizeof(uint32_t)));
    g->dst = static_cast<uint32_t *>(glorp_malloc(num_edges * sizeof(uint32_t)));
    g->weights = static_cast<float *>(glorp_malloc(num_edges * sizeof(float)));

    for (uint32_t i = 0; i < num_edges; i++) {
        g->offsets[edges[i].u + 1u]++;
    }
    for (uint32_t u = 0; u < num_nodes; u++) {
        g->offsets[u + 1u] += g->offsets[u];
    }

    auto *cursor = static_cast<uint32_t *>(glorp_malloc(num_nodes * sizeof(uint32_t)));
    for (uint32_t u = 0; u < num_nodes; u++) cursor[u] = g->offsets[u];

    auto *flat_u = static_cast<uint32_t *>(glorp_malloc(num_edges * sizeof(uint32_t)));
    for (uint32_t i = 0; i < num_edges; i++) {
        uint32_t u = edges[i].u;
        uint32_t pos = cursor[u]++;
        g->dst[pos] = edges[i].v;
        g->weights[pos] = edges[i].w;
    }

    /* Sort adjacency slices per node by neighbor ID for deterministic canonical layout */
    for (uint32_t u = 0; u < num_nodes; u++) {
        uint32_t lo = g->offsets[u];
        uint32_t hi = g->offsets[u + 1u];
        for (uint32_t i = lo + 1u; i < hi; i++) {
            uint32_t kv = g->dst[i];
            float kw = g->weights[i];
            uint32_t j = i;
            while (j > lo && g->dst[j - 1u] > kv) {
                g->dst[j] = g->dst[j - 1u];
                g->weights[j] = g->weights[j - 1u];
                j--;
            }
            g->dst[j] = kv;
            g->weights[j] = kw;
        }
        for (uint32_t i = lo; i < hi; i++) flat_u[i] = u;
    }

    g->edge_lookup.build(num_edges, flat_u, g->dst);
    glorp_free(flat_u);
    glorp_free(cursor);
    return g;
}

static inline void append_undirected(EdgeEntry *buf, uint32_t &cnt, uint32_t cap, uint32_t u, uint32_t v, float w) {
    if (cnt + 2u > cap || u == v) return;
    buf[cnt++] = {u, v, w};
    buf[cnt++] = {v, u, w};
}

CsrGraph *gen_sbm_graph(uint32_t num_nodes, uint32_t num_blocks, uint64_t seed) {
    uint32_t cap = num_nodes * 24u;
    auto *buf = static_cast<EdgeEntry *>(glorp_malloc(cap * sizeof(EdgeEntry)));
    uint32_t cnt = 0;
    uint64_t rng = seed;

    for (uint32_t u = 0; u < num_nodes; u++) {
        uint32_t bu = (u * num_blocks) / num_nodes;
        for (uint32_t v = u + 1u; v < num_nodes; v++) {
            uint32_t bv = (v * num_blocks) / num_nodes;
            uint32_t prob = (bu == bv) ? 140u : 12u;
            if ((glorp_splitmix64(&rng) % 1000ULL) < prob) {
                float w = (bu == bv)
                    ? (1.5f + 0.25f * float(glorp_splitmix64(&rng) & 7ULL))
                    : (0.4f + 0.1f * float(glorp_splitmix64(&rng) & 3ULL));
                append_undirected(buf, cnt, cap, u, v, w);
            }
        }
    }
    /* Ensure ring connectivity */
    for (uint32_t u = 0; u < num_nodes; u++) {
        append_undirected(buf, cnt, cap, u, (u + 1u) % num_nodes, 1.0f);
    }

    CsrGraph *g = build_csr_from_edges(num_nodes, buf, cnt);
    glorp_free(buf);
    return g;
}

CsrGraph *gen_ba_graph(uint32_t num_nodes, uint32_t m_attach, uint64_t seed) {
    uint32_t cap = num_nodes * m_attach * 2u + 64u;
    auto *buf = static_cast<EdgeEntry *>(glorp_malloc(cap * sizeof(EdgeEntry)));
    auto *stubs = static_cast<uint32_t *>(glorp_malloc(cap * sizeof(uint32_t)));
    uint32_t cnt = 0;
    uint32_t stub_cnt = 0;
    uint64_t rng = seed;

    uint32_t init_k = m_attach + 1u;
    for (uint32_t u = 0; u < init_k; u++) {
        for (uint32_t v = u + 1u; v < init_k; v++) {
            float w = 0.8f + 0.2f * float((u + v) & 3u);
            append_undirected(buf, cnt, cap, u, v, w);
            stubs[stub_cnt++] = u;
            stubs[stub_cnt++] = v;
        }
    }

    for (uint32_t u = init_k; u < num_nodes; u++) {
        uint32_t chosen[16];
        uint32_t got = 0;
        uint32_t guard = 0;
        while (got < m_attach && guard < 128u) {
            guard++;
            uint32_t target = stubs[glorp_splitmix64(&rng) % stub_cnt];
            bool dup = false;
            for (uint32_t k = 0; k < got; k++) {
                if (chosen[k] == target) { dup = true; break; }
            }
            if (!dup) {
                chosen[got++] = target;
                float w = 0.5f + 0.25f * float(glorp_splitmix64(&rng) & 7ULL);
                append_undirected(buf, cnt, cap, u, target, w);
                stubs[stub_cnt++] = u;
                stubs[stub_cnt++] = target;
            }
        }
    }

    CsrGraph *g = build_csr_from_edges(num_nodes, buf, cnt);
    glorp_free(stubs);
    glorp_free(buf);
    return g;
}

CsrGraph *gen_watts_strogatz_graph(uint32_t num_nodes, uint32_t half_k, uint32_t rewire_permille, uint64_t seed) {
    uint32_t cap = num_nodes * half_k * 2u + 32u;
    auto *buf = static_cast<EdgeEntry *>(glorp_malloc(cap * sizeof(EdgeEntry)));
    uint32_t cnt = 0;
    uint64_t rng = seed;

    for (uint32_t u = 0; u < num_nodes; u++) {
        for (uint32_t d = 1u; d <= half_k; d++) {
            uint32_t v = (u + d) % num_nodes;
            if ((glorp_splitmix64(&rng) % 1000ULL) < rewire_permille) {
                uint32_t alt = uint32_t(glorp_splitmix64(&rng) % num_nodes);
                if (alt != u) v = alt;
            }
            float w = 1.0f + 0.15f * float(glorp_splitmix64(&rng) & 7ULL);
            append_undirected(buf, cnt, cap, u, v, w);
        }
    }

    CsrGraph *g = build_csr_from_edges(num_nodes, buf, cnt);
    glorp_free(buf);
    return g;
}
