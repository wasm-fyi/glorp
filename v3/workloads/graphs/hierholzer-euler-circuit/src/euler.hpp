#pragma once

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>
#include "glorp_shim.h"

extern "C" {
int32_t euler_check_parity_exn(int32_t odd_cnt, int32_t edge_cnt);
}

template <typename T>
struct Vec {
    T* data = nullptr;
    uint32_t sz = 0;
    uint32_t cap = 0;

    void reserve(uint32_t need) {
        if (need <= cap) return;
        uint32_t c = cap ? cap : 16;
        while (c < need) c <<= 1;
        data = static_cast<T*>(glorp_realloc(data, static_cast<size_t>(c) * sizeof(T)));
        cap = c;
    }

    void push_back(const T& v) {
        if (sz == cap) reserve(cap ? cap * 2 : 16);
        data[sz++] = v;
    }

    T pop_back() { return data[--sz]; }
    bool empty() const { return sz == 0; }
    T& operator[](uint32_t i) { return data[i]; }
    const T& operator[](uint32_t i) const { return data[i]; }
};

struct WeightedEdge {
    uint32_t u;
    uint32_t v;
    uint32_t w;
};

struct MultiGraph {
    uint32_t n = 0;
    Vec<WeightedEdge> edges;
    Vec<uint32_t> deg;

    void init(uint32_t num_v) {
        n = num_v;
        deg.data = static_cast<uint32_t*>(glorp_calloc(num_v, sizeof(uint32_t)));
        deg.sz = num_v;
        deg.cap = num_v;
    }

    void add_edge(uint32_t u, uint32_t v, uint32_t w) {
        edges.push_back({u, v, w});
        deg[u]++;
        deg[v]++;
    }
};

struct EulerTourResult {
    uint32_t edge_count = 0;
    uint32_t odd_count = 0;
    uint64_t original_weight = 0;
    uint64_t added_weight = 0;
    uint64_t tour_weight = 0;
    uint64_t digest = 0;
};

EulerTourResult solve_hierholzer_and_cpp(MultiGraph& g, uint32_t start, uint64_t seed);
EulerTourResult solve_directed_hierholzer(uint32_t n, const WeightedEdge* edges, uint32_t m, uint32_t start, uint64_t seed);
