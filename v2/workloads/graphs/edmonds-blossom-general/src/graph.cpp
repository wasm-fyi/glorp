#include "graph.hpp"
#include "arena.hpp"

bool CsrGraph::has_edge(int32_t u, int32_t v) const {
    if (u < 0 || u >= num_vertices || v < 0 || v >= num_vertices) return false;
    int32_t lo = offsets[u];
    int32_t hi = offsets[u + 1];
    while (lo < hi) {
        int32_t mid = lo + ((hi - lo) >> 1);
        int32_t w = adj[mid];
        if (w == v) return true;
        if (w < v) lo = mid + 1;
        else hi = mid;
    }
    return false;
}

GraphBuilder::GraphBuilder(int32_t n, int32_t capacity_hint)
    : n_(n), count_(0), cap_(capacity_hint > 16 ? capacity_hint : 16) {
    edges_ = arena_alloc<EdgePair>(static_cast<size_t>(cap_));
}

void GraphBuilder::add_edge(int32_t u, int32_t v) {
    if (u == v || u < 0 || v < 0 || u >= n_ || v >= n_) return;
    if (u > v) {
        int32_t tmp = u;
        u = v;
        v = tmp;
    }
    if (count_ == cap_) {
        int32_t new_cap = cap_ * 2;
        EdgePair* next = arena_alloc<EdgePair>(static_cast<size_t>(new_cap));
        for (int32_t i = 0; i < count_; i++) next[i] = edges_[i];
        edges_ = next;
        cap_ = new_cap;
    }
    edges_[count_++] = EdgePair{u, v};
}

static void sort_i32(int32_t* a, int32_t n) {
    // Shell sort (deterministic, in-place, O(n log^2 n), zero recursion)
    for (int32_t gap = n >> 1; gap > 0; gap >>= 1) {
        for (int32_t i = gap; i < n; i++) {
            int32_t tmp = a[i];
            int32_t j = i;
            while (j >= gap && a[j - gap] > tmp) {
                a[j] = a[j - gap];
                j -= gap;
            }
            a[j] = tmp;
        }
    }
}

CsrGraph GraphBuilder::build() const {
    CsrGraph g;
    g.num_vertices = n_;
    int32_t* deg = arena_calloc<int32_t>(static_cast<size_t>(n_));
    for (int32_t i = 0; i < count_; i++) {
        deg[edges_[i].u]++;
        deg[edges_[i].v]++;
    }

    int32_t* raw_off = arena_alloc<int32_t>(static_cast<size_t>(n_ + 1));
    raw_off[0] = 0;
    for (int32_t i = 0; i < n_; i++) {
        raw_off[i + 1] = raw_off[i] + deg[i];
    }

    int32_t total_dir = raw_off[n_];
    int32_t* raw_adj = arena_alloc<int32_t>(static_cast<size_t>(total_dir > 0 ? total_dir : 1));
    int32_t* cursor = arena_alloc<int32_t>(static_cast<size_t>(n_));
    for (int32_t i = 0; i < n_; i++) cursor[i] = raw_off[i];

    for (int32_t i = 0; i < count_; i++) {
        int32_t u = edges_[i].u;
        int32_t v = edges_[i].v;
        raw_adj[cursor[u]++] = v;
        raw_adj[cursor[v]++] = u;
    }

    // Sort and deduplicate adjacency list of each vertex
    g.offsets = arena_alloc<int32_t>(static_cast<size_t>(n_ + 1));
    int32_t* dedup_adj = arena_alloc<int32_t>(static_cast<size_t>(total_dir > 0 ? total_dir : 1));
    int32_t write_pos = 0;
    for (int32_t i = 0; i < n_; i++) {
        g.offsets[i] = write_pos;
        int32_t start = raw_off[i];
        int32_t len = raw_off[i + 1] - start;
        if (len > 1) sort_i32(raw_adj + start, len);
        int32_t prev = -1;
        for (int32_t k = 0; k < len; k++) {
            int32_t w = raw_adj[start + k];
            if (w != prev) {
                dedup_adj[write_pos++] = w;
                prev = w;
            }
        }
    }
    g.offsets[n_] = write_pos;
    g.adj = dedup_adj;
    g.num_edges = write_pos / 2;
    return g;
}

CsrGraph gen_petersen_10() {
    GraphBuilder gb(10, 20);
    for (int32_t i = 0; i < 5; i++) {
        gb.add_edge(i, (i + 1) % 5);
        gb.add_edge(i, i + 5);
        gb.add_edge(5 + i, 5 + ((i + 2) % 5));
    }
    return gb.build();
}

CsrGraph gen_petersen_chain(int32_t num_blocks, int32_t ring_n, int32_t step_k, uint64_t seed) {
    // Chain of Generalized Petersen GP(ring_n, step_k) blocks with odd-cycle stems & cross-bridges
    SplitMix64 rng(seed);
    int32_t block_v = 2 * ring_n + 1; // +1 extra odd stem vertex per block
    int32_t n = num_blocks * block_v;
    GraphBuilder gb(n, n * 3);

    for (int32_t b = 0; b < num_blocks; b++) {
        int32_t base = b * block_v;
        for (int32_t i = 0; i < ring_n; i++) {
            gb.add_edge(base + i, base + ((i + 1) % ring_n));
            gb.add_edge(base + i, base + ring_n + i);
            gb.add_edge(base + ring_n + i, base + ring_n + ((i + step_k) % ring_n));
        }
        // Attach odd-degree stem hub inside each block to create hypomatchable subgraphs
        int32_t hub = base + 2 * ring_n;
        gb.add_edge(hub, base + (b % ring_n));
        gb.add_edge(hub, base + ring_n + ((b * 3 + 1) % ring_n));
        gb.add_edge(hub, base + ((b * 2 + 2) % ring_n));

        if (b + 1 < num_blocks) {
            int32_t next_base = (b + 1) * block_v;
            int32_t u1 = base + static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(ring_n)));
            int32_t v1 = next_base + static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(ring_n)));
            gb.add_edge(u1, v1);
            if ((b & 1) == 0) {
                int32_t u2 = base + ring_n + static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(ring_n)));
                int32_t v2 = next_base + 2 * ring_n;
                gb.add_edge(u2, v2);
            }
        }
    }
    return gb.build();
}

CsrGraph gen_nested_blossom_tower(int32_t num_towers, int32_t odd_cycle_len, uint64_t seed) {
    // Hierarchical nested odd-cycle blossoms:
    // Each tower consists of an outer odd cycle of `odd_cycle_len` inner odd cycles,
    // each inner cycle having `odd_cycle_len` vertices, plus stem paths creating deep
    // multi-level nested blossom contractions & path lifting.
    SplitMix64 rng(seed);
    int32_t L = (odd_cycle_len | 1);
    if (L < 3) L = 3;
    int32_t tower_v = L * L + 2; // L sub-blossoms of size L + 2 entry/exit stems
    int32_t n = num_towers * tower_v;
    GraphBuilder gb(n, n * 3);

    for (int32_t t = 0; t < num_towers; t++) {
        int32_t tbase = t * tower_v;
        // Build L inner odd cycles
        for (int32_t c = 0; c < L; c++) {
            int32_t cbase = tbase + c * L;
            for (int32_t i = 0; i < L; i++) {
                gb.add_edge(cbase + i, cbase + ((i + 1) % L));
            }
            // Add an internal chord to form nested 3-cycles inside 5/7-cycles
            if (L >= 5) {
                gb.add_edge(cbase + 1, cbase + 3);
            }
        }
        // Connect the L inner odd cycles into an outer odd super-cycle
        for (int32_t c = 0; c < L; c++) {
            int32_t next_c = (c + 1) % L;
            int32_t u = tbase + c * L + ((c * 2) % L);
            int32_t v = tbase + next_c * L + ((next_c * 2 + 1) % L);
            gb.add_edge(u, v);
        }
        // Attach entry & exit stems to opposite sides of the super-blossom
        int32_t stem_in = tbase + L * L;
        int32_t stem_out = tbase + L * L + 1;
        gb.add_edge(stem_in, tbase + 0);
        gb.add_edge(stem_out, tbase + (L / 2) * L + 2);

        if (t > 0) {
            int32_t prev_out = (t - 1) * tower_v + L * L + 1;
            gb.add_edge(prev_out, stem_in);
            // Occasional odd-jump chord between towers for 3rd-level blossoms
            if (t >= 2 && (t % 2 == 0)) {
                int32_t back = (t - 2) * tower_v + static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(L * L)));
                int32_t cur = tbase + static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(L * L)));
                gb.add_edge(back, cur);
            }
        }
    }
    return gb.build();
}

CsrGraph gen_triangulated_mesh_with_holes(int32_t rows, int32_t cols, uint64_t seed) {
    SplitMix64 rng(seed);
    int32_t n = rows * cols;
    GraphBuilder gb(n, n * 4);

    // Deterministic odd-shaped holes that induce irregular odd cycles around cavities
    uint8_t* active = arena_alloc<uint8_t>(static_cast<size_t>(n));
    for (int32_t r = 0; r < rows; r++) {
        for (int32_t c = 0; c < cols; c++) {
            bool hole = ((r % 5 == 2) && (c % 5 == 2)) ||
                        ((r % 7 == 4) && (c % 6 == 3) && (rng.next_u32(3) == 0));
            active[r * cols + c] = hole ? 0 : 1;
        }
    }

    for (int32_t r = 0; r < rows; r++) {
        for (int32_t c = 0; c < cols; c++) {
            int32_t u = r * cols + c;
            if (!active[u]) continue;
            if (c + 1 < cols && active[u + 1]) gb.add_edge(u, u + 1);
            if (r + 1 < rows && active[u + cols]) gb.add_edge(u, u + cols);
            // Alternating triangulation diagonals create dense 3-cycles everywhere
            if (r + 1 < rows && c + 1 < cols && active[u + cols + 1] && ((r + c) & 1) == 0) {
                gb.add_edge(u, u + cols + 1);
            }
            if (r + 1 < rows && c > 0 && active[u + cols - 1] && ((r + c) & 1) == 1) {
                gb.add_edge(u, u + cols - 1);
            }
        }
    }
    return gb.build();
}

CsrGraph gen_erdos_renyi_critical(int32_t n, uint32_t avg_deg_x10, uint64_t seed) {
    SplitMix64 rng(seed);
    int32_t target_edges = static_cast<int32_t>((static_cast<uint64_t>(n) * avg_deg_x10) / 20ULL);
    GraphBuilder gb(n, target_edges + n);
    for (int32_t e = 0; e < target_edges; e++) {
        int32_t u = static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(n)));
        int32_t v = static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(n)));
        gb.add_edge(u, v);
    }
    return gb.build();
}

CsrGraph gen_odd_clique_ring(int32_t num_cliques, int32_t clique_size, uint64_t seed) {
    SplitMix64 rng(seed);
    int32_t K = (clique_size | 1);
    if (K < 3) K = 3;
    int32_t n = num_cliques * K;
    GraphBuilder gb(n, num_cliques * (K * (K - 1) / 2 + 3));

    for (int32_t c = 0; c < num_cliques; c++) {
        int32_t base = c * K;
        // Odd clique K_K
        for (int32_t i = 0; i < K; i++) {
            for (int32_t j = i + 1; j < K; j++) {
                gb.add_edge(base + i, base + j);
            }
        }
        // Sparse bridges to next clique + occasional odd-skip chord
        int32_t next_base = ((c + 1) % num_cliques) * K;
        gb.add_edge(base + (c % K), next_base + ((c + 1) % K));
        if ((c % 3) == 0) {
            int32_t jump_base = ((c + 3) % num_cliques) * K;
            gb.add_edge(base + static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(K))),
                        jump_base + static_cast<int32_t>(rng.next_u32(static_cast<uint32_t>(K))));
        }
    }
    return gb.build();
}

CsrGraph gen_scale_free_triadic(int32_t n, int32_t m_attach, uint64_t seed) {
    SplitMix64 rng(seed);
    GraphBuilder gb(n, n * (m_attach + 2));

    // Start from an odd seed clique K_5
    int32_t init_k = m_attach + 2;
    if (init_k < 5) init_k = 5;
    if (init_k > n) init_k = n;

    int32_t* endpoints = arena_alloc<int32_t>(static_cast<size_t>(n * (m_attach + 2) * 2 + 64));
    int32_t ep_len = 0;

    auto record_edge = [&](int32_t u, int32_t v) {
        gb.add_edge(u, v);
        endpoints[ep_len++] = u;
        endpoints[ep_len++] = v;
    };

    for (int32_t i = 0; i < init_k; i++) {
        for (int32_t j = i + 1; j < init_k; j++) {
            record_edge(i, j);
        }
    }

    for (int32_t v = init_k; v < n; v++) {
        int32_t first_target = -1;
        for (int32_t e = 0; e < m_attach; e++) {
            int32_t target = endpoints[rng.next_u32(static_cast<uint32_t>(ep_len))];
            record_edge(v, target);
            if (e == 0) {
                first_target = target;
            } else if (first_target >= 0 && first_target != target && (rng.next_u32(3) == 0)) {
                // Triad closure creates odd 3-cycles across scale-free hubs
                record_edge(first_target, target);
            }
        }
    }
    return gb.build();
}
