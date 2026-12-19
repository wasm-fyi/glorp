module colgen;

import types;
import simplex;
import knapsack;

fn CutStockResult solve_cutting_stock(CutStockWorkspace* ws, CutStockInstance* inst) {
    CutStockResult res;
    res.lp_rolls_scaled = 0;
    res.ip_rolls = 0;
    res.trim_waste = 0;
    res.patterns_generated = 0;
    res.simplex_pivots = 0;
    res.verified = false;

    uint m = inst.m;
    simplex::init_basis(ws, inst);

    // Gilmore-Gomory Column Generation loop
    for (uint cg = 0; cg < 400; cg++) {
        res.simplex_pivots += simplex::solve_master_lp(ws, inst);

        // Clamp tiny negative numerical noise in duals before knapsack pricing
        for (uint i = 0; i < m; i++) {
            if (ws.duals[i] < 0.0) ws.duals[i] = 0.0;
        }

        double max_profit = knapsack::solve_unbounded_knapsack(ws, inst);
        double reduced_cost = 1.0 - max_profit;
        if (reduced_cost >= -1e-6) {
            break; // LP relaxation optimum reached!
        }

        if (ws.num_patterns >= types::MAX_PATTERNS) break;

        // Check duplicate pattern safeguard
        bool dup = false;
        for (uint p = 0; p < ws.num_patterns; p++) {
            bool same = true;
            uint off = p * types::MAX_ITEMS;
            for (uint i = 0; i < m; i++) {
                if (ws.pat_mat[off + i] != ws.cand_pat[i]) {
                    same = false;
                    break;
                }
            }
            if (same) {
                dup = true;
                break;
            }
        }
        if (dup) break;

        uint new_p = ws.num_patterns++;
        uint off = new_p * types::MAX_ITEMS;
        for (uint i = 0; i < m; i++) {
            ws.pat_mat[off + i] = ws.cand_pat[i];
        }
        res.patterns_generated++;

        if (!simplex::pivot_column(ws, m, new_p)) {
            break;
        }
        res.simplex_pivots++;
        if ((res.simplex_pivots & 31) == 0) {
            simplex::refactor_basis(ws, inst);
        }
    }

    // Final LP polish & refactorization
    simplex::refactor_basis(ws, inst);
    res.simplex_pivots += simplex::solve_master_lp(ws, inst);

    double lp_obj = 0.0;
    for (uint r = 0; r < m; r++) {
        if (ws.basis[r] < types::MAX_PATTERNS && ws.x_b[r] > 0.0) {
            lp_obj += ws.x_b[r];
        }
    }
    res.lp_rolls_scaled = (ulong)(lp_obj * 10000.0 + 0.5);

    // Integer rounding of LP solution + residual FFD completion
    for (uint p = 0; p < ws.num_patterns; p++) {
        ws.int_rolls[p] = 0;
    }
    for (uint i = 0; i < m; i++) {
        ws.rem_demand[i] = inst.demands[i];
        ws.order_idx[i] = i;
    }

    uint total_ip_rolls = 0;
    for (uint r = 0; r < m; r++) {
        uint col = ws.basis[r];
        if (col >= types::MAX_PATTERNS) continue;
        uint cnt = types::floor_d(ws.x_b[r] + 1e-7);
        if (cnt == 0) continue;

        // Avoid over-cutting beyond residual demand too aggressively: take min needed or floor
        ws.int_rolls[col] += cnt;
        total_ip_rolls += cnt;
        uint off = col * types::MAX_ITEMS;
        for (uint i = 0; i < m; i++) {
            uint cut = cnt * ws.pat_mat[off + i];
            if (cut >= ws.rem_demand[i]) {
                ws.rem_demand[i] = 0;
            } else {
                ws.rem_demand[i] -= cut;
            }
        }
    }

    // Sort item indices by width descending for residual First-Fit Decreasing (FFD)
    for (uint a = 0; a < m; a++) {
        for (uint b = a + 1; b < m; b++) {
            if (inst.widths[ws.order_idx[b]] > inst.widths[ws.order_idx[a]]) {
                uint t = ws.order_idx[a];
                ws.order_idx[a] = ws.order_idx[b];
                ws.order_idx[b] = t;
            }
        }
    }

    // Pack residual unmet demands greedily into full stock rolls
    while (true) {
        uint rem_len = inst.stock_len;
        bool placed = false;
        uint[types::MAX_ITEMS] cur_pat;
        for (uint i = 0; i < m; i++) cur_pat[i] = 0;

        for (uint k = 0; k < m; k++) {
            uint idx = ws.order_idx[k];
            uint w = inst.widths[idx];
            while (ws.rem_demand[idx] > 0 && w <= rem_len) {
                rem_len -= w;
                ws.rem_demand[idx]--;
                cur_pat[idx]++;
                placed = true;
            }
        }
        if (!placed) break;
        total_ip_rolls++;
    }

    // Verify all demands covered and compute exact trim waste
    uint total_demand_area = 0;
    for (uint i = 0; i < m; i++) {
        if (ws.rem_demand[i] != 0) return res;
        total_demand_area += inst.widths[i] * inst.demands[i];
    }

    // Verify every generated pattern fits stock_len
    for (uint p = 0; p < ws.num_patterns; p++) {
        uint plen = 0;
        uint off = p * types::MAX_ITEMS;
        for (uint i = 0; i < m; i++) {
            plen += ws.pat_mat[off + i] * inst.widths[i];
        }
        if (plen > inst.stock_len) return res;
    }

    uint total_stock_area = total_ip_rolls * inst.stock_len;
    if (total_stock_area < total_demand_area) return res;
    // IP rolls must be >= ceil(LP_obj - 1e-5)
    if ((double)total_ip_rolls + 1e-5 < lp_obj) return res;

    res.ip_rolls = total_ip_rolls;
    res.trim_waste = total_stock_area - total_demand_area;
    res.verified = true;
    return res;
}
