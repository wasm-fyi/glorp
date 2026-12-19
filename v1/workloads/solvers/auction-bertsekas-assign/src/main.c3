module main;

import auction;

AuctionWorkspace g_ws;

fn ulong splitmix64(ulong* state) {
    ulong z = (*state + 0x9e3779b97f4a7c15);
    *state = z;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong rng = 0xB347_5E4A_5000_0001;
    ulong digest = 14695981039346656037;

    // 1. Small exact cross-validation against O(n * 2^n) bitmask DP (n = 8, 10, 12)
    uint[3] small_ns = { 8, 10, 12 };
    for (uint s = 0; s < 3; s++) {
        uint n = small_ns[s];
        for (uint i = 0; i < n * n; i++) {
            g_ws.dense_cost[i] = (long)(splitmix64(&rng) % 500);
        }
        AuctionResult res = auction::solve_dense(&g_ws, n);
        long exact = auction::exact_bitmask_dp(&g_ws, n);
        if (res.total_profit != exact) {
            return 0xDEAD0001;
        }
        digest = fnv_mix(digest, (ulong)res.total_profit);
        digest = fnv_mix(digest, res.match_hash);
    }

    // 2. Medium/large dense instances (n = 48, n = 80, and degenerate equal-banded n = 64)
    uint[2] large_ns = { 48, 80 };
    for (uint k = 0; k < 2; k++) {
        uint n = large_ns[k];
        for (uint i = 0; i < n * n; i++) {
            g_ws.dense_cost[i] = (long)(splitmix64(&rng) % 10000);
        }
        AuctionResult res = auction::solve_dense(&g_ws, n);
        digest = fnv_mix(digest, (ulong)res.total_profit);
        digest = fnv_mix(digest, res.match_hash);
        digest = fnv_mix(digest, res.total_bids);
        digest = fnv_mix(digest, res.eps_rounds);
    }

    // Degenerate banded profit matrix (many ties)
    {
        uint n = 64;
        for (uint i = 0; i < n; i++) {
            for (uint j = 0; j < n; j++) {
                long band = (long)(((i + j) % 8) * 100);
                g_ws.dense_cost[i * n + j] = band + (long)(splitmix64(&rng) % 5);
            }
        }
        AuctionResult res = auction::solve_dense(&g_ws, n);
        digest = fnv_mix(digest, (ulong)res.total_profit);
        digest = fnv_mix(digest, res.match_hash);
    }

    // 3. Sparse CSR bipartite assignment (n = 128, degree 10 per bidder + shifted bijection backbone)
    {
        uint n = 128;
        uint e_idx = 0;
        for (uint i = 0; i < n; i++) {
            g_ws.csr_head[i] = e_idx;
            // Guaranteed permutation backbone edge (i -> (i * 37 + 11) % n)
            uint[10] cols;
            cols[0] = (i * 37 + 11) % n;
            uint deg = 1;
            while (deg < 10) {
                uint c = (uint)(splitmix64(&rng) % n);
                bool dup = false;
                for (uint d = 0; d < deg; d++) {
                    if (cols[d] == c) {
                        dup = true;
                        break;
                    }
                }
                if (!dup) {
                    cols[deg] = c;
                    deg++;
                }
            }
            for (uint d = 0; d < deg; d++) {
                g_ws.csr_col[e_idx] = cols[d];
                g_ws.csr_val[e_idx] = 100 + (long)(splitmix64(&rng) % 2000);
                e_idx++;
            }
        }
        g_ws.csr_head[n] = e_idx;

        AuctionResult res = auction::solve_sparse_csr(&g_ws, n);
        digest = fnv_mix(digest, (ulong)res.total_profit);
        digest = fnv_mix(digest, res.match_hash);
        digest = fnv_mix(digest, res.total_bids);
    }

    return digest;
}
