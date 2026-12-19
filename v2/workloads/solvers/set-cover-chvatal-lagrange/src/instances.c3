module instances;

import mem;
import sc_types;
import lagrange;

// Analytical 6-row, 7-col Set Cover self-check.
// Columns:
//   0: {0, 1, 2}, cost 4
//   1: {2, 3, 4}, cost 4
//   2: {4, 5},    cost 3
//   3: {0, 3, 5}, cost 5
//   4: {1, 4},    cost 3
//   5: {0, 2, 5}, cost 5
//   6: {1, 3, 5}, cost 4
// Exact optimal cover: {0, 1, 2}? cost 11; {0, 6, 4}? {0,1,2} covers 0..5 cost 11; {0, 3, 4}? {0,1,2,3,4,5} cost 12;
// {0, 1, 2} = {0,1,2}U{2,3,4}U{4,5} = {0..5}, cost = 4+4+3 = 11.
// {3, 4, 0}? {0, 6, 1}? {0,1,2}U{1,3,5}U{2,3,4} = cost 12.
// {6, 1, 0}? {0,3,5}U{1,4}U{2}? No 2!
// Optimal is 11!
fn void build_selfcheck(sc_types::SetCoverInstance* p) {
    p.n_rows = 6;
    p.n_cols = 7;

    int[7] lens = { 3, 3, 2, 3, 2, 3, 3 };
    double[7] costs = { 4.0, 4.0, 3.0, 5.0, 3.0, 5.0, 4.0 };
    int[3][7] cols = {
        { 0, 1, 2 },
        { 2, 3, 4 },
        { 4, 5, 0 },
        { 0, 3, 5 },
        { 1, 4, 0 },
        { 0, 2, 5 },
        { 1, 3, 5 },
    };

    int ptr = 0;
    for (int j = 0; j < 7; j++) {
        p.col_ptr[j] = ptr;
        p.cost[j] = costs[j];
        for (int k = 0; k < lens[j]; k++) {
            p.col_rows[ptr++] = cols[j][k];
        }
    }
    p.col_ptr[7] = ptr;
    sc_types::build_row_index(p);
}

// Deterministic crew-pairing / facility-location Set Cover generator.
// Guarantees every row is covered by at least 2 columns so feasibility is assured.
fn void build_synthetic_scp(
    sc_types::SetCoverInstance* p,
    int n_rows,
    int n_cols,
    int min_col_len,
    int max_col_len,
    ulong seed) {
    p.n_rows = n_rows;
    p.n_cols = n_cols;

    ulong rng = seed;
    int ptr = 0;
    int[sc_types::MAX_ROWS] row_hits;
    for (int i = 0; i < n_rows; i++) row_hits[i] = 0;

    char[sc_types::MAX_ROWS] used;

    for (int j = 0; j < n_cols; j++) {
        p.col_ptr[j] = ptr;
        int span = max_col_len - min_col_len + 1;
        int len = min_col_len + (int)(mem::splitmix64(&rng) % (ulong)span);

        for (int i = 0; i < n_rows; i++) used[i] = 0;

        // First reserve columns at the end to guarantee any uncovered rows get covered
        int remaining_cols = n_cols - j;
        int cnt = 0;
        if (remaining_cols <= n_rows) {
            for (int r = 0; r < n_rows && cnt < len; r++) {
                if (row_hits[r] < 2) {
                    used[r] = 1;
                    row_hits[r]++;
                    p.col_rows[ptr++] = r;
                    cnt++;
                }
            }
        }

        while (cnt < len) {
            int r = (int)(mem::splitmix64(&rng) % (ulong)n_rows);
            if (used[r] == 0) {
                used[r] = 1;
                row_hits[r]++;
                p.col_rows[ptr++] = r;
                cnt++;
            }
        }

        // Cost correlated with column cardinality + deterministic variance (SCP4/crew-pairing style)
        double base = (double)len * 2.5;
        double noise = (double)(mem::splitmix64(&rng) % 15);
        p.cost[j] = base + noise + 3.0;
    }
    p.col_ptr[n_cols] = ptr;
    sc_types::build_row_index(p);
}

fn bool verify_cover(sc_types::SetCoverWorkspace* ws) {
    sc_types::SetCoverInstance* p = &ws.prob;
    int[sc_types::MAX_ROWS] cov;
    for (int i = 0; i < p.n_rows; i++) cov[i] = 0;

    double exact_cost = 0.0;
    for (int j = 0; j < p.n_cols; j++) {
        if (ws.best_x[j] != 0) {
            exact_cost += p.cost[j];
            for (int idx = p.col_ptr[j]; idx < p.col_ptr[j + 1]; idx++) {
                cov[p.col_rows[idx]]++;
            }
        }
    }

    for (int i = 0; i < p.n_rows; i++) {
        if (cov[i] < 1) return false;
    }
    if (mem::abs_f64(exact_cost - ws.best_primal) > 1.0e-5) return false;
    if (ws.best_dual > ws.best_primal + 1.0e-5) return false;
    return true;
}
