module knapsack;

import types;

// Exact Unbounded Knapsack DP for Gilmore-Gomory pricing subproblem:
// Maximize sum_{i=0..m-1} duals[i] * a_i  s.t.  sum_{i=0..m-1} widths[i] * a_i <= stock_len.
// Returns best dual profit; fills ws.cand_pat[0..m-1] and verifies width constraint.
fn double solve_unbounded_knapsack(CutStockWorkspace* ws, CutStockInstance* inst) {
    uint cap = inst.stock_len;
    uint m = inst.m;

    for (uint c = 0; c <= cap; c++) {
        ws.kp_dp[c] = 0.0;
        ws.kp_choice[c] = -1;
    }

    for (uint i = 0; i < m; i++) {
        uint w = inst.widths[i];
        double v = ws.duals[i];
        if (v <= 1e-12 || w == 0 || w > cap) continue;
        for (uint c = w; c <= cap; c++) {
            double cand = ws.kp_dp[c - w] + v;
            if (cand > ws.kp_dp[c] + 1e-12) {
                ws.kp_dp[c] = cand;
                ws.kp_choice[c] = (int)i;
            }
        }
    }

    double best_val = 0.0;
    uint best_c = 0;
    for (uint c = 0; c <= cap; c++) {
        if (ws.kp_dp[c] > best_val + 1e-12) {
            best_val = ws.kp_dp[c];
            best_c = c;
        }
    }

    for (uint i = 0; i < m; i++) {
        ws.cand_pat[i] = 0;
    }

    uint cur = best_c;
    while (cur > 0 && ws.kp_choice[cur] >= 0) {
        uint idx = (uint)ws.kp_choice[cur];
        ws.cand_pat[idx]++;
        cur -= inst.widths[idx];
    }

    // Recompute exact profit directly from integer counts
    double exact_profit = 0.0;
    uint used_len = 0;
    for (uint i = 0; i < m; i++) {
        exact_profit += ws.duals[i] * (double)ws.cand_pat[i];
        used_len += inst.widths[i] * ws.cand_pat[i];
    }
    if (used_len > cap) {
        return 0.0;
    }
    return exact_profit;
}
