#pragma once

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>
#include "glorp_shim.h"

extern "C" {
int64_t sssp_guard_weight_exn(int64_t w, int32_t edge_id);
uint64_t sssp_guard_monotone_exn(uint64_t key, uint64_t last);
}

static constexpr uint64_t INF_DIST = 0x3FFFFFFFFFFFFFFFULL;

template <typename T>
struct PodVec {
    T* data = nullptr;
    uint32_t sz = 0;
    uint32_t cap = 0;

    void reserve(uint32_t new_cap) {
        if (new_cap <= cap) return;
        uint32_t c = cap ? cap : 8;
        while (c < new_cap) c <<= 1;
        data = static_cast<T*>(glorp_realloc(data, static_cast<size_t>(c) * sizeof(T)));
        cap = c;
    }

    void resize(uint32_t n, const T& val) {
        reserve(n);
        for (uint32_t i = sz; i < n; ++i) data[i] = val;
        sz = n;
    }

    void push_back(const T& v) {
        if (sz == cap) reserve(cap ? cap * 2 : 8);
        data[sz++] = v;
    }

    T pop_back() {
        return data[--sz];
    }

    void clear() { sz = 0; }
    bool empty() const { return sz == 0; }
    T& operator[](uint32_t i) { return data[i]; }
    const T& operator[](uint32_t i) const { return data[i]; }
};

struct RawWeightedEdge {
    uint32_t u;
    uint32_t v;
    uint64_t w;
};

struct CsrGraph {
    uint32_t n = 0;
    uint32_t m = 0;
    uint32_t source = 0;
    uint64_t max_weight = 0;
    uint32_t* offsets = nullptr;
    uint32_t* targets = nullptr;
    uint64_t* weights = nullptr;
};

struct SsspResult {
    uint64_t* dist = nullptr;
    int32_t* parent = nullptr;
    uint64_t pops = 0;
    uint64_t relaxations = 0;
    uint64_t redistributions = 0;
};

CsrGraph build_csr_graph(uint32_t n, uint32_t source, const RawWeightedEdge* edges, uint32_t m);

SsspResult solve_dial_sssp(const CsrGraph& g);
SsspResult solve_radix_heap_sssp(const CsrGraph& g);
uint64_t verify_and_digest_sssp(const CsrGraph& g, const SsspResult& res, uint64_t seed);

struct CorpusEntry {
    CsrGraph graph;
    bool run_dial;
};

uint32_t build_sssp_corpus(CorpusEntry* out, uint32_t max_entries);
