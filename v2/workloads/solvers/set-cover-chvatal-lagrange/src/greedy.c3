module greedy;

import mem;
import sc_types;

// Caprara-Fischetti-Toth Lagrangian-priced greedy heuristic + redundancy removal.
fn double cft_greedy_cover(sc_types::SetCoverWorkspace* ws, double* u, double* rc_in) {
    sc_types::SetCoverInstance* p = &ws.prob;
    int m = p.n_rows;
    int n = p.n_cols;

    ws.greedy_runs++;

    for (int i = 0; i < m; i++) ws.cover_cnt[i] = 0;
    for (int j = 0; j < n; j++) {
        ws.cur_x[j] = ws.fixed_in[j];
        ws.col_uncov[j] = p.col_ptr[j + 1] - p.col_ptr[j];
    }

    int uncov_rows = m;
    double total_cost = 0.0;

    // Account for any fixed columns
    for (int j = 0; j < n; j++) {
        if (ws.cur_x[j] != 0) {
            total_cost += p.cost[j];
            for (int idx = p.col_ptr[j]; idx < p.col_ptr[j + 1]; idx++) {
                int r = p.col_rows[idx];
                if (ws.cover_cnt[r] == 0) {
                    uncov_rows--;
                    for (int ridx = p.row_ptr[r]; ridx < p.row_ptr[r + 1]; ridx++) {
                        ws.col_uncov[p.row_cols[ridx]]--;
                    }
                }
                ws.cover_cnt[r]++;
            }
        }
    }

    // Greedy selection using CFT Lagrangian score
    while (uncov_rows > 0) {
        int best_col = -1;
        double best_score = 1.0e30;

        for (int j = 0; j < n; j++) {
            if (ws.cur_x[j] != 0) continue;
            int cov = ws.col_uncov[j];
            if (cov <= 0) continue;

            // Compute dynamic Lagrangian reduced cost over currently uncovered rows
            double dyn_rc = p.cost[j];
            for (int idx = p.col_ptr[j]; idx < p.col_ptr[j + 1]; idx++) {
                int r = p.col_rows[idx];
                if (ws.cover_cnt[r] == 0) {
                    dyn_rc -= u[r];
                }
            }

            double score = (dyn_rc >= 0.0) ? (dyn_rc / (double)cov) : (dyn_rc * (double)cov);
            if (score < best_score) {
                best_score = score;
                best_col = j;
            }
        }

        if (best_col < 0) {
            return 1.0e30; // Infeasible instance
        }

        ws.cur_x[best_col] = 1;
        total_cost += p.cost[best_col];
        for (int idx = p.col_ptr[best_col]; idx < p.col_ptr[best_col + 1]; idx++) {
            int r = p.col_rows[idx];
            if (ws.cover_cnt[r] == 0) {
                uncov_rows--;
                for (int ridx = p.row_ptr[r]; ridx < p.row_ptr[r + 1]; ridx++) {
                    ws.col_uncov[p.row_cols[ridx]]--;
                }
            }
            ws.cover_cnt[r]++;
        }
    }

    // Redundancy elimination: scan selected columns in descending cost order
    // (tie-breaking by larger rc_in) and drop any column whose rows remain covered >= 1.
    int[sc_types::MAX_COLS] sel;
    int n_sel = 0;
    for (int j = 0; j < n; j++) {
        if (ws.cur_x[j] != 0 && ws.fixed_in[j] == 0) {
            sel[n_sel++] = j;
        }
    }

    // Insertion sort selected columns by descending cost
    for (int a = 1; a < n_sel; a++) {
        int key = sel[a];
        double kc = p.cost[key];
        int b = a - 1;
        while (b >= 0 && p.cost[sel[b]] < kc) {
            sel[b + 1] = sel[b];
            b--;
        }
        sel[b + 1] = key;
    }

    for (int k = 0; k < n_sel; k++) {
        int j = sel[k];
        bool redundant = true;
        for (int idx = p.col_ptr[j]; idx < p.col_ptr[j + 1]; idx++) {
            if (ws.cover_cnt[p.col_rows[idx]] <= 1) {
                redundant = false;
                break;
            }
        }
        if (redundant) {
            ws.cur_x[j] = 0;
            total_cost -= p.cost[j];
            ws.redundancies_removed++;
            for (int idx = p.col_ptr[j]; idx < p.col_ptr[j + 1]; idx++) {
                ws.cover_cnt[p.col_rows[idx]]--;
            }
        }
    }

    return total_cost;
}
