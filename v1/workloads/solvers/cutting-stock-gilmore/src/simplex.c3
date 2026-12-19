module simplex;

import types;

// Initialize basis to pure single-item patterns pat[i] = floor(L / w_i) * e_i
fn void init_basis(CutStockWorkspace* ws, CutStockInstance* inst) {
    uint m = inst.m;
    uint cap = inst.stock_len;
    ws.num_patterns = m;

    for (uint p = 0; p < m; p++) {
        for (uint i = 0; i < m; i++) {
            ws.pat_mat[p * types::MAX_ITEMS + i] = 0;
            ws.b_inv[p * types::MAX_ITEMS + i] = 0.0;
        }
        uint k = cap / inst.widths[p];
        if (k == 0) k = 1;
        ws.pat_mat[p * types::MAX_ITEMS + p] = k;
        ws.basis[p] = p;
        ws.b_inv[p * types::MAX_ITEMS + p] = 1.0 / (double)k;
        ws.x_b[p] = (double)inst.demands[p] / (double)k;
    }
}

// Fetch entry (row r, col col_id) of constraint matrix A (pattern or surplus -e_i)
fn double get_col_entry(CutStockWorkspace* ws, uint col_id, uint r) @inline {
    if (col_id < types::MAX_PATTERNS) {
        return (double)ws.pat_mat[col_id * types::MAX_ITEMS + r];
    }
    uint s_idx = col_id - types::MAX_PATTERNS;
    return (s_idx == r) ? -1.0 : 0.0;
}

fn double get_col_cost(uint col_id) @inline {
    return (col_id < types::MAX_PATTERNS) ? 1.0 : 0.0;
}

// Re-factorize B^-1 and x_B from scratch using Gauss-Jordan with partial pivoting
fn bool refactor_basis(CutStockWorkspace* ws, CutStockInstance* inst) {
    uint m = inst.m;
    for (uint r = 0; r < m; r++) {
        for (uint c = 0; c < m; c++) {
            ws.lu_tmp[r * types::MAX_ITEMS + c] = get_col_entry(ws, ws.basis[c], r);
            ws.b_inv[r * types::MAX_ITEMS + c] = (r == c) ? 1.0 : 0.0;
        }
    }

    for (uint k = 0; k < m; k++) {
        uint piv = k;
        double best = types::fabs_d(ws.lu_tmp[k * types::MAX_ITEMS + k]);
        for (uint r = k + 1; r < m; r++) {
            double v = types::fabs_d(ws.lu_tmp[r * types::MAX_ITEMS + k]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1e-12) return false;

        if (piv != k) {
            for (uint c = 0; c < m; c++) {
                double t1 = ws.lu_tmp[k * types::MAX_ITEMS + c];
                ws.lu_tmp[k * types::MAX_ITEMS + c] = ws.lu_tmp[piv * types::MAX_ITEMS + c];
                ws.lu_tmp[piv * types::MAX_ITEMS + c] = t1;
                double t2 = ws.b_inv[k * types::MAX_ITEMS + c];
                ws.b_inv[k * types::MAX_ITEMS + c] = ws.b_inv[piv * types::MAX_ITEMS + c];
                ws.b_inv[piv * types::MAX_ITEMS + c] = t2;
            }
        }

        double inv_diag = 1.0 / ws.lu_tmp[k * types::MAX_ITEMS + k];
        for (uint c = 0; c < m; c++) {
            ws.lu_tmp[k * types::MAX_ITEMS + c] *= inv_diag;
            ws.b_inv[k * types::MAX_ITEMS + c] *= inv_diag;
        }

        for (uint r = 0; r < m; r++) {
            if (r == k) continue;
            double factor = ws.lu_tmp[r * types::MAX_ITEMS + k];
            if (types::fabs_d(factor) < 1e-14) continue;
            for (uint c = 0; c < m; c++) {
                ws.lu_tmp[r * types::MAX_ITEMS + c] -= factor * ws.lu_tmp[k * types::MAX_ITEMS + c];
                ws.b_inv[r * types::MAX_ITEMS + c] -= factor * ws.b_inv[k * types::MAX_ITEMS + c];
            }
        }
    }

    // Recompute x_B = B^-1 * d
    for (uint r = 0; r < m; r++) {
        double sum = 0.0;
        for (uint c = 0; c < m; c++) {
            sum += ws.b_inv[r * types::MAX_ITEMS + c] * (double)inst.demands[c];
        }
        ws.x_b[r] = (sum < 0.0 && sum > -1e-9) ? 0.0 : sum;
    }
    return true;
}

// Compute dual shadow prices pi^T = c_B^T * B^-1
fn void compute_duals(CutStockWorkspace* ws, uint m) {
    for (uint j = 0; j < m; j++) {
        double sum = 0.0;
        for (uint r = 0; r < m; r++) {
            sum += get_col_cost(ws.basis[r]) * ws.b_inv[r * types::MAX_ITEMS + j];
        }
        ws.duals[j] = sum;
    }
}

// Pivot entering column col_id into basis via minimum ratio test
fn bool pivot_column(CutStockWorkspace* ws, uint m, uint col_id) {
    // col_u = B^-1 * a_col
    for (uint r = 0; r < m; r++) {
        double sum = 0.0;
        for (uint c = 0; c < m; c++) {
            sum += ws.b_inv[r * types::MAX_ITEMS + c] * get_col_entry(ws, col_id, c);
        }
        ws.col_u[r] = sum;
    }

    int leave = -1;
    double min_ratio = 1e300;
    for (uint r = 0; r < m; r++) {
        double u_r = ws.col_u[r];
        if (u_r > 1e-9) {
            double ratio = ws.x_b[r] / u_r;
            if (ratio < 0.0) ratio = 0.0;
            if (leave < 0 || ratio < min_ratio - 1e-11 ||
                (types::fabs_d(ratio - min_ratio) <= 1e-11 && ws.basis[r] < ws.basis[(uint)leave])) {
                min_ratio = ratio;
                leave = (int)r;
            }
        }
    }
    if (leave < 0) return false;

    uint lr = (uint)leave;
    double piv = ws.col_u[lr];
    double inv_piv = 1.0 / piv;

    ws.x_b[lr] *= inv_piv;
    for (uint c = 0; c < m; c++) {
        ws.b_inv[lr * types::MAX_ITEMS + c] *= inv_piv;
    }

    for (uint r = 0; r < m; r++) {
        if (r == lr) continue;
        double u_r = ws.col_u[r];
        if (types::fabs_d(u_r) < 1e-13) continue;
        ws.x_b[r] -= u_r * ws.x_b[lr];
        if (ws.x_b[r] < 0.0 && ws.x_b[r] > -1e-9) ws.x_b[r] = 0.0;
        for (uint c = 0; c < m; c++) {
            ws.b_inv[r * types::MAX_ITEMS + c] -= u_r * ws.b_inv[lr * types::MAX_ITEMS + c];
        }
    }

    ws.basis[lr] = col_id;
    return true;
}

// Solve current master LP over existing pattern pool + virtual surplus columns
fn uint solve_master_lp(CutStockWorkspace* ws, CutStockInstance* inst) {
    uint m = inst.m;
    uint pivots = 0;

    for (uint iter = 0; iter < 1500; iter++) {
        compute_duals(ws, m);

        int enter_col = -1;
        double best_rc = -1e-7;

        // Check surplus columns (-e_i, cost 0 => reduced cost = +pi_i)
        for (uint i = 0; i < m; i++) {
            double rc = ws.duals[i];
            if (rc < best_rc) {
                best_rc = rc;
                enter_col = (int)(types::MAX_PATTERNS + i);
            }
        }

        // Check existing patterns in pool (cost 1 => reduced cost = 1 - pi^T a_p)
        for (uint p = 0; p < ws.num_patterns; p++) {
            double dot = 0.0;
            uint off = p * types::MAX_ITEMS;
            for (uint i = 0; i < m; i++) {
                dot += ws.duals[i] * (double)ws.pat_mat[off + i];
            }
            double rc = 1.0 - dot;
            if (rc < best_rc) {
                best_rc = rc;
                enter_col = (int)p;
            }
        }

        if (enter_col < 0) break;

        if (!pivot_column(ws, m, (uint)enter_col)) {
            break;
        }
        pivots++;
        if ((pivots & 31) == 0) {
            refactor_basis(ws, inst);
        }
    }

    compute_duals(ws, m);
    return pivots;
}
