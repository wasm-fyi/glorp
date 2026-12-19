module auction;

const uint MAX_N = 128;
const uint MAX_NNZ = 2048;
const long NEG_INF = -1_000_000_000_000_000;

struct AuctionWorkspace {
    long[MAX_N * MAX_N] dense_cost;
    int[MAX_N] row_to_col;
    int[MAX_N] col_to_row;
    long[MAX_N] price;
    uint[MAX_N * 2] queue;
    // Sparse CSR graph
    uint[MAX_N + 1] csr_head;
    uint[MAX_NNZ] csr_col;
    long[MAX_NNZ] csr_val;
}

struct AuctionResult {
    long total_profit;
    ulong total_bids;
    ulong eps_rounds;
    ulong match_hash;
}

fn AuctionResult solve_dense(AuctionWorkspace* ws, uint n) {
    long scale = (long)(n + 1);
    long max_abs = 1;
    for (uint i = 0; i < n * n; i++) {
        long v = ws.dense_cost[i];
        if (v < 0) v = -v;
        if (v > max_abs) max_abs = v;
    }

    for (uint j = 0; j < n; j++) {
        ws.price[j] = 0;
    }

    long eps = (max_abs * scale) / 4;
    if (eps < 1) eps = 1;

    ulong bids = 0;
    ulong rounds = 0;
    uint q_cap = MAX_N * 2;

    while (true) {
        rounds++;
        for (uint i = 0; i < n; i++) {
            ws.row_to_col[i] = -1;
            ws.col_to_row[i] = -1;
            ws.queue[i] = i;
        }
        uint q_head = 0;
        uint q_tail = n;
        uint assigned = 0;

        while (assigned < n) {
            uint i = ws.queue[q_head];
            q_head++;
            if (q_head >= q_cap) q_head = 0;

            long best1 = NEG_INF;
            long best2 = NEG_INF;
            uint j1 = 0;
            uint row_off = i * n;

            for (uint j = 0; j < n; j++) {
                long val = ws.dense_cost[row_off + j] * scale - ws.price[j];
                if (val > best1) {
                    best2 = best1;
                    best1 = val;
                    j1 = j;
                } else if (val > best2) {
                    best2 = val;
                }
            }

            long gamma = best1 - best2 + eps;
            ws.price[j1] += gamma;
            bids++;

            int prev = ws.col_to_row[j1];
            ws.col_to_row[j1] = (int)i;
            ws.row_to_col[i] = (int)j1;

            if (prev >= 0) {
                ws.row_to_col[(uint)prev] = -1;
                ws.queue[q_tail] = (uint)prev;
                q_tail++;
                if (q_tail >= q_cap) q_tail = 0;
            } else {
                assigned++;
            }
        }

        if (eps == 1) break;
        eps = eps / 5;
        if (eps < 1) eps = 1;
    }

    long total = 0;
    ulong mhash = 14695981039346656037;
    for (uint i = 0; i < n; i++) {
        uint j = (uint)ws.row_to_col[i];
        total += ws.dense_cost[i * n + j];
        mhash ^= (ulong)j;
        mhash *= 1099511628211;
    }

    AuctionResult res;
    res.total_profit = total;
    res.total_bids = bids;
    res.eps_rounds = rounds;
    res.match_hash = mhash;
    return res;
}

fn AuctionResult solve_sparse_csr(AuctionWorkspace* ws, uint n) {
    long scale = (long)(n + 1);
    long max_abs = 1;
    uint nnz = ws.csr_head[n];
    for (uint e = 0; e < nnz; e++) {
        long v = ws.csr_val[e];
        if (v < 0) v = -v;
        if (v > max_abs) max_abs = v;
    }

    for (uint j = 0; j < n; j++) {
        ws.price[j] = 0;
    }

    long eps = (max_abs * scale) / 4;
    if (eps < 1) eps = 1;

    ulong bids = 0;
    ulong rounds = 0;
    uint q_cap = MAX_N * 2;

    while (true) {
        rounds++;
        for (uint i = 0; i < n; i++) {
            ws.row_to_col[i] = -1;
            ws.col_to_row[i] = -1;
            ws.queue[i] = i;
        }
        uint q_head = 0;
        uint q_tail = n;
        uint assigned = 0;

        while (assigned < n) {
            uint i = ws.queue[q_head];
            q_head++;
            if (q_head >= q_cap) q_head = 0;

            uint e_start = ws.csr_head[i];
            uint e_end = ws.csr_head[i + 1];

            long best1 = NEG_INF;
            long best2 = NEG_INF;
            uint j1 = ws.csr_col[e_start];

            for (uint e = e_start; e < e_end; e++) {
                uint j = ws.csr_col[e];
                long val = ws.csr_val[e] * scale - ws.price[j];
                if (val > best1) {
                    best2 = best1;
                    best1 = val;
                    j1 = j;
                } else if (val > best2) {
                    best2 = val;
                }
            }

            long gamma = (best2 > NEG_INF / 2) ? (best1 - best2 + eps) : (eps * 4);
            ws.price[j1] += gamma;
            bids++;

            int prev = ws.col_to_row[j1];
            ws.col_to_row[j1] = (int)i;
            ws.row_to_col[i] = (int)j1;

            if (prev >= 0) {
                ws.row_to_col[(uint)prev] = -1;
                ws.queue[q_tail] = (uint)prev;
                q_tail++;
                if (q_tail >= q_cap) q_tail = 0;
            } else {
                assigned++;
            }
        }

        if (eps == 1) break;
        eps = eps / 5;
        if (eps < 1) eps = 1;
    }

    long total = 0;
    ulong mhash = 14695981039346656037;
    for (uint i = 0; i < n; i++) {
        uint j = (uint)ws.row_to_col[i];
        uint e_start = ws.csr_head[i];
        uint e_end = ws.csr_head[i + 1];
        for (uint e = e_start; e < e_end; e++) {
            if (ws.csr_col[e] == j) {
                total += ws.csr_val[e];
                break;
            }
        }
        mhash ^= (ulong)j;
        mhash *= 1099511628211;
    }

    AuctionResult res;
    res.total_profit = total;
    res.total_bids = bids;
    res.eps_rounds = rounds;
    res.match_hash = mhash;
    return res;
}

// Exact O(n * 2^n) bitmask DP reference for n <= 12
fn long exact_bitmask_dp(AuctionWorkspace* ws, uint n) {
    long[4096] dp;
    uint states = 1u << n;
    for (uint m = 0; m < states; m++) dp[m] = NEG_INF;
    dp[0] = 0;

    for (uint m = 0; m < states; m++) {
        long cur = dp[m];
        if (cur <= NEG_INF / 2) continue;
        uint row = 0;
        uint tmp = m;
        while (tmp != 0) {
            row += (tmp & 1);
            tmp >>= 1;
        }
        if (row >= n) continue;
        uint row_off = row * n;
        for (uint j = 0; j < n; j++) {
            if ((m & (1u << j)) == 0) {
                long cand = cur + ws.dense_cost[row_off + j];
                uint nm = m | (1u << j);
                if (cand > dp[nm]) dp[nm] = cand;
            }
        }
    }
    return dp[states - 1];
}
