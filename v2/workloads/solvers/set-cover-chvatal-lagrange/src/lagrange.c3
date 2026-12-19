module lagrange;

import mem;
import sc_types;
import greedy;

fn void solve_set_cover_cft(sc_types::SetCoverWorkspace* ws, int max_iters) {
    sc_types::SetCoverInstance* p = &ws.prob;
    int m = p.n_rows;
    int mp = p.m_pad;
    int n = p.n_cols;

    for (int i = 0; i < sc_types::MAX_ROWS; i++) {
        ws.u[i] = 0.0;
        ws.best_u[i] = 0.0;
        ws.subgrad[i] = 0;
    }
    for (int j = 0; j < n; j++) {
        ws.fixed_in[j] = 0;
        ws.best_x[j] = 0;
        ws.red_cost[j] = p.cost[j];
    }

    // Standard CFT multiplier initialization: u[i] = min_{j in R_i} c_j / |C_j|
    for (int i = 0; i < m; i++) {
        double best_u_i = 1.0e30;
        for (int ridx = p.row_ptr[i]; ridx < p.row_ptr[i + 1]; ridx++) {
            int j = p.row_cols[ridx];
            int len = p.col_ptr[j + 1] - p.col_ptr[j];
            if (len > 0) {
                double val = p.cost[j] / (double)len;
                if (val < best_u_i) best_u_i = val;
            }
        }
        ws.u[i] = (best_u_i < 1.0e20) ? best_u_i : 0.0;
        ws.best_u[i] = ws.u[i];
    }

    ws.best_primal = 1.0e30;
    ws.best_dual = -1.0e30;
    ws.subgrad_iters = 0;
    ws.greedy_runs = 0;
    ws.redundancies_removed = 0;

    // Initial greedy primal
    double init_val = greedy::cft_greedy_cover(ws, &ws.u[0], &ws.red_cost[0]);
    if (init_val < ws.best_primal) {
        ws.best_primal = init_val;
        for (int j = 0; j < n; j++) ws.best_x[j] = ws.cur_x[j];
    }

    double lambda = 0.4;
    int no_improve = 0;

    for (int iter = 0; iter < max_iters; iter++) {
        ws.subgrad_iters = iter + 1;

        for (int i = 0; i < mp; i++) ws.subgrad[i] = 0;
        for (int i = 0; i < m; i++) ws.subgrad[i] = 1;

        double neg_rc_sum = 0.0;

        // Solve Lagrangian subproblem: x_j = 1 iff rc_j < 0
        for (int j = 0; j < n; j++) {
            double rc = p.cost[j];
            for (int idx = p.col_ptr[j]; idx < p.col_ptr[j + 1]; idx++) {
                rc -= ws.u[p.col_rows[idx]];
            }
            ws.red_cost[j] = rc;
            if (rc < 0.0) {
                ws.lag_x[j] = 1;
                neg_rc_sum += rc;
                for (int idx = p.col_ptr[j]; idx < p.col_ptr[j + 1]; idx++) {
                    ws.subgrad[p.col_rows[idx]]--;
                }
            } else {
                ws.lag_x[j] = 0;
            }
        }

        double l_u = mem::simd_sum_f64(&ws.u[0], mp) + neg_rc_sum;
        if (l_u > ws.best_dual) {
            ws.best_dual = l_u;
            for (int i = 0; i < m; i++) ws.best_u[i] = ws.u[i];
            no_improve = 0;
        } else {
            no_improve++;
        }

        // Periodically run Lagrangian-priced greedy completion
        if ((iter % 10) == 0 || iter == max_iters - 1) {
            double p_val = greedy::cft_greedy_cover(ws, &ws.u[0], &ws.red_cost[0]);
            if (p_val < ws.best_primal) {
                ws.best_primal = p_val;
                for (int j = 0; j < n; j++) ws.best_x[j] = ws.cur_x[j];
            }
        }

        if (ws.best_primal - ws.best_dual < 0.999) {
            break;
        }

        int gnorm2 = mem::simd_norm2_i32(&ws.subgrad[0], mp);
        if (gnorm2 == 0) {
            // Check complementary slackness -> optimal if satisfied
            break;
        }

        if (no_improve >= 18) {
            lambda *= 0.6;
            no_improve = 0;
            if (lambda < 1.0e-4) break;
        }

        double gap = ws.best_primal - l_u;
        if (gap < 1.0) gap = 1.0;
        double step = lambda * gap / (double)gnorm2;

        mem::simd_subgrad_step(&ws.u[0], &ws.subgrad[0], step, mp);
        for (int i = m; i < mp; i++) ws.u[i] = 0.0;
    }

    // Final greedy sweep at best_u
    double final_p = greedy::cft_greedy_cover(ws, &ws.best_u[0], &ws.red_cost[0]);
    if (final_p < ws.best_primal) {
        ws.best_primal = final_p;
        for (int j = 0; j < n; j++) ws.best_x[j] = ws.cur_x[j];
    }
}
