#include "flow_network.hpp"
#include "glorp_shim.h"

void FlowNetwork::init(int32_t num_vertices, int32_t max_directed_edges) {
    n = num_vertices;
    m_pairs = 0;
    edge_cap = max_directed_edges * 2;
    max_edge_cap = 0;
    head = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(n)));
    edges = static_cast<ResidualEdge *>(glorp_malloc(sizeof(ResidualEdge) * static_cast<size_t>(edge_cap)));
    for (int32_t i = 0; i < n; ++i) {
        head[i] = -1;
    }
}

void FlowNetwork::add_edge(int32_t u, int32_t v, uint64_t cap) {
    int32_t fwd = m_pairs * 2;
    int32_t rev = fwd + 1;
    if (rev >= edge_cap || u == v || cap == 0) {
        return;
    }
    edges[fwd] = ResidualEdge{v, head[u], cap, cap};
    head[u] = fwd;
    edges[rev] = ResidualEdge{u, head[v], 0ULL, 0ULL};
    head[v] = rev;
    if (cap > max_edge_cap) {
        max_edge_cap = cap;
    }
    ++m_pairs;
}

void build_layered_bottleneck_net(FlowNetwork &net, int32_t layers, int32_t width, uint64_t seed) {
    int32_t n = 2 + layers * width;
    int32_t est_edges = width * 2 + (layers - 1) * width * 6 + n * 2;
    net.init(n, est_edges);
    uint64_t st = seed;
    int32_t s = 0;
    int32_t t = n - 1;

    for (int32_t j = 0; j < width; ++j) {
        uint64_t c1 = (1ULL << 22) + (glorp_splitmix64(&st) & ((1ULL << 22) - 1ULL));
        net.add_edge(s, 1 + j, c1);
        uint64_t c2 = (1ULL << 22) + (glorp_splitmix64(&st) & ((1ULL << 22) - 1ULL));
        net.add_edge(1 + (layers - 1) * width + j, t, c2);
    }

    for (int32_t l = 0; l < layers - 1; ++l) {
        for (int32_t j = 0; j < width; ++j) {
            int32_t u = 1 + l * width + j;
            for (int32_t k = 0; k < 4; ++k) {
                uint64_t r = glorp_splitmix64(&st);
                int32_t nj = static_cast<int32_t>(r % static_cast<uint64_t>(width));
                int32_t v = 1 + (l + 1) * width + nj;
                uint64_t shift = (r >> 16) % 24ULL;
                uint64_t cap = (1ULL << shift) + ((r >> 24) & 0x3ffULL);
                if (l == layers / 2) {
                    cap = (cap >> 8) + 17ULL; // Tight mid-layer bottleneck
                }
                net.add_edge(u, v, cap);
            }
            // Cross-edges within same layer to exercise backward residual augmentation
            if ((glorp_splitmix64(&st) & 3ULL) == 0ULL && j + 1 < width) {
                int32_t peer = 1 + l * width + j + 1;
                net.add_edge(u, peer, 1ULL + (glorp_splitmix64(&st) & 0xffffULL));
            }
        }
    }
}

void build_grid_scaling_net(FlowNetwork &net, int32_t rows, int32_t cols, uint64_t seed) {
    int32_t n = rows * cols;
    net.init(n, n * 5);
    uint64_t st = seed;
    for (int32_t r = 0; r < rows; ++r) {
        for (int32_t c = 0; c < cols; ++c) {
            int32_t u = r * cols + c;
            if (c + 1 < cols) {
                uint64_t x = glorp_splitmix64(&st);
                uint64_t cap = (1ULL << (x % 26ULL)) + ((x >> 12) & 0xfffULL);
                net.add_edge(u, u + 1, cap);
            }
            if (r + 1 < rows) {
                uint64_t x = glorp_splitmix64(&st);
                uint64_t cap = (1ULL << (x % 24ULL)) + ((x >> 12) & 0xfffULL);
                net.add_edge(u, u + cols, cap);
            }
            if (r + 1 < rows && c + 1 < cols) {
                uint64_t x = glorp_splitmix64(&st);
                if ((x & 1ULL) == 0ULL) {
                    net.add_edge(u, u + cols + 1, 1ULL + (x & 0x7ffffULL));
                }
            }
            if (r > 0 && c + 1 < cols && ((glorp_splitmix64(&st) & 3ULL) == 0ULL)) {
                net.add_edge(u, (r - 1) * cols + c + 1, 1ULL + (glorp_splitmix64(&st) & 0x3fffULL));
            }
        }
    }
}

void build_dense_circulation_net(FlowNetwork &net, int32_t n, int32_t edges_per_node, uint64_t seed) {
    net.init(n, n * (edges_per_node + 2));
    uint64_t st = seed;
    int32_t s = 0;
    int32_t t = n - 1;
    for (int32_t u = 0; u < n - 1; ++u) {
        for (int32_t k = 0; k < edges_per_node; ++k) {
            uint64_t r = glorp_splitmix64(&st);
            int32_t v = 1 + static_cast<int32_t>(r % static_cast<uint64_t>(n - 1));
            if (v != u) {
                uint64_t cap = (1ULL << ((r >> 10) % 27ULL)) + ((r >> 20) & 0xffffULL);
                net.add_edge(u, v, cap);
            }
        }
        if (u > 0 && (u % 7) == 0) {
            net.add_edge(u, t, 1ULL + (glorp_splitmix64(&st) & 0xfffffULL));
        }
    }
    for (int32_t k = 1; k < n && k <= 16; ++k) {
        net.add_edge(s, k, 1ULL << 26);
    }
}
