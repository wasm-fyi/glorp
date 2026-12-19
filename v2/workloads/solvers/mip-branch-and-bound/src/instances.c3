module instances;

import mem;
import mip_types;

fn void prob_reset(mip_types::MipProblem* p, int n_vars, int n_cons) {
    p.n_vars = n_vars;
    p.n_cons = n_cons;
    p.n_cols = n_vars + n_cons;

    for (int j = 0; j < mip_types::MAX_COLS; j++) {
        p.obj[j] = 0.0;
        p.orig_lb[j] = 0.0;
        p.orig_ub[j] = 0.0;
    }
    for (int i = 0; i < mip_types::MAX_COLS * mip_types::MAX_CONS; i++) {
        p.a_col[i] = 0.0;
    }
    for (int i = 0; i < mip_types::MAX_CONS * mip_types::MAX_VARS; i++) {
        p.a_row[i] = 0.0;
    }
    for (int i = 0; i < mip_types::MAX_CONS; i++) {
        p.rhs[i] = 0.0;
        p.is_eq[i] = 0;
    }
    for (int j = 0; j < n_vars; j++) {
        p.is_binary[j] = 1;
        p.orig_lb[j] = 0.0;
        p.orig_ub[j] = 1.0;
    }
    for (int i = 0; i < n_cons; i++) {
        int s = n_vars + i;
        p.obj[s] = 0.0;
        p.orig_lb[s] = 0.0;
        p.orig_ub[s] = mip_types::INF_BOUND;
        p.a_col[s * mip_types::MAX_CONS + i] = 1.0;
    }
}

fn void prob_set_a(mip_types::MipProblem* p, int row, int col, double val) @inline {
    p.a_row[row * mip_types::MAX_VARS + col] = val;
    p.a_col[col * mip_types::MAX_CONS + row] = val;
}

fn void prob_set_eq(mip_types::MipProblem* p, int row, double rhs) {
    p.rhs[row] = rhs;
    p.is_eq[row] = 1;
    p.orig_ub[p.n_vars + row] = 0.0; // fixed slack s_i == 0
}

// Instance 0: Exact analytical self-check (0-1 Knapsack with known optimum = -35)
// Maximize 10 x0 + 15 x1 + 20 x2 + 12 x3 + 8 x4 + 7 x5
// Subject to 4 x0 + 6 x1 + 8 x2 + 5 x3 + 3 x4 + 3 x5 <= 14
// Optimal: x1=1, x2=1 (w=14, val=35) -> min objective = -35.0
fn void build_selfcheck_knapsack(mip_types::MipProblem* p) {
    prob_reset(p, 6, 2);
    double[6] vals = { 10.0, 15.0, 20.0, 12.0, 8.0, 7.0 };
    double[6] wts  = {  4.0,  6.0,  8.0,  5.0, 3.0, 3.0 };
    for (int j = 0; j < 6; j++) {
        p.obj[j] = -vals[j];
        prob_set_a(p, 0, j, wts[j]);
    }
    p.rhs[0] = 14.0;
    // Cardinality conflict: x0 + x2 + x3 <= 2
    prob_set_a(p, 1, 0, 1.0);
    prob_set_a(p, 1, 2, 1.0);
    prob_set_a(p, 1, 3, 1.0);
    p.rhs[1] = 2.0;
}

// Instance 1: Multidimensional 0-1 Knapsack (24 binary items, 8 resource dimensions)
fn void build_mkp(mip_types::MipProblem* p) {
    int nv = 24;
    int nc = 8;
    prob_reset(p, nv, nc);
    ulong rng = 0x1122334455667788;

    for (int j = 0; j < nv; j++) {
        ulong r = mem::splitmix64(&rng);
        double profit = 18.0 + (double)(r % 45);
        p.obj[j] = -profit;
    }

    for (int i = 0; i < nc; i++) {
        double sum_w = 0.0;
        for (int j = 0; j < nv; j++) {
            ulong r = mem::splitmix64(&rng);
            double w = 3.0 + (double)(r % 19);
            prob_set_a(p, i, j, w);
            sum_w += w;
        }
        // Tight capacity around 42-50% of total weight
        p.rhs[i] = mem::floor_f64(sum_w * (0.42 + 0.01 * (double)i));
    }
}

// Instance 2: Uncapacitated Facility Location (5 facilities, 5 customers -> 30 binary vars)
// Variables: y_0..y_4 (open facility f), x_{f,c} at 5 + f*5 + c (assign customer c to f)
// Constraints:
//   - For each customer c (5 eqs): sum_f x_{f,c} == 1
//   - Strong linking inequalities (25 rows): x_{f,c} - y_f <= 0
fn void build_facility_location(mip_types::MipProblem* p) {
    int nf = 5;
    int nc = 5;
    int nv = nf + nf * nc; // 30 binary vars
    int m = nc + nf * nc;  // 30 constraints
    prob_reset(p, nv, m);

    ulong rng = 0xA5A5F0F012345678;

    // Facility opening costs
    for (int f = 0; f < nf; f++) {
        ulong r = mem::splitmix64(&rng);
        p.obj[f] = 35.0 + (double)(r % 30);
    }

    // Assignment costs
    for (int f = 0; f < nf; f++) {
        for (int c = 0; c < nc; c++) {
            ulong r = mem::splitmix64(&rng);
            int idx = nf + f * nc + c;
            p.obj[idx] = 8.0 + (double)(r % 28);
        }
    }

    // Customer assignment equalities
    for (int c = 0; c < nc; c++) {
        for (int f = 0; f < nf; f++) {
            prob_set_a(p, c, nf + f * nc + c, 1.0);
        }
        prob_set_eq(p, c, 1.0);
    }

    // Linking constraints: x_{f,c} - y_f <= 0
    int row = nc;
    for (int f = 0; f < nf; f++) {
        for (int c = 0; c < nc; c++) {
            prob_set_a(p, row, nf + f * nc + c, 1.0);
            prob_set_a(p, row, f, -1.0);
            p.rhs[row] = 0.0;
            row++;
        }
    }
}

// Instance 3: Weighted Set Covering / Crew Scheduling (26 binary shifts, 16 coverage legs)
// Minimize sum c_j x_j  s.t.  sum_{j covers i} x_j >= 1  (written as -sum x_j <= -1)
fn void build_set_cover(mip_types::MipProblem* p) {
    int nv = 26;
    int nc = 16;
    prob_reset(p, nv, nc);
    ulong rng = 0xCAFEBABE09876543;

    for (int j = 0; j < nv; j++) {
        ulong r = mem::splitmix64(&rng);
        p.obj[j] = 12.0 + (double)(r % 36);
    }

    // Guarantee each row is covered by at least 3 columns (structured + pseudorandom)
    for (int i = 0; i < nc; i++) {
        int c0 = i % nv;
        int c1 = (i * 3 + 5) % nv;
        int c2 = (i * 7 + 11) % nv;
        prob_set_a(p, i, c0, -1.0);
        prob_set_a(p, i, c1, -1.0);
        prob_set_a(p, i, c2, -1.0);

        for (int j = 0; j < nv; j++) {
            ulong r = mem::splitmix64(&rng);
            if ((r % 100) < 18) {
                prob_set_a(p, i, j, -1.0);
            }
        }
        p.rhs[i] = -1.0;
    }
}

// Instance 4: Generalized Assignment Problem (4 agents x 7 jobs = 28 binary vars, 11 constraints)
// Each job assigned to exactly 1 agent; each agent has resource capacity limit.
fn void build_gap(mip_types::MipProblem* p) {
    int na = 4;
    int nj = 7;
    int nv = na * nj; // 28 binary vars
    int nc = nj + na; // 7 job equalities + 4 agent capacities
    prob_reset(p, nv, nc);
    ulong rng = 0xDEADBEEF13572468;

    for (int a = 0; a < na; a++) {
        for (int j = 0; j < nj; j++) {
            int idx = a * nj + j;
            ulong r1 = mem::splitmix64(&rng);
            ulong r2 = mem::splitmix64(&rng);
            p.obj[idx] = 10.0 + (double)(r1 % 35);
            double res = 4.0 + (double)(r2 % 11);
            prob_set_a(p, j, idx, 1.0);
            prob_set_a(p, nj + a, idx, res);
        }
    }

    for (int j = 0; j < nj; j++) {
        prob_set_eq(p, j, 1.0);
    }

    // Agent capacities: generous enough to guarantee feasibility while remaining tightly constrained
    double[4] caps = { 26.0, 25.0, 27.0, 26.0 };
    for (int a = 0; a < na; a++) {
        p.rhs[nj + a] = caps[a];
    }
}

// Instance 5: Combinatorial Auction Winner Determination with Conflict Cliques
// (26 bids, 12 item uniqueness constraints + 6 clique/budget constraints)
fn void build_combinatorial_auction(mip_types::MipProblem* p) {
    int nv = 26;
    int n_items = 12;
    int nc = n_items + 6;
    prob_reset(p, nv, nc);
    ulong rng = 0x777788889999AAAA;

    for (int b = 0; b < nv; b++) {
        ulong r = mem::splitmix64(&rng);
        int bundle_sz = 2 + (int)(r % 3); // 2 to 4 items per bid
        double price = 15.0 * (double)bundle_sz + (double)((r >> 8) % 25);
        p.obj[b] = -price;
        for (int k = 0; k < bundle_sz; k++) {
            ulong r2 = mem::splitmix64(&rng);
            int item = (int)((b * 3 + k * 5 + (int)(r2 % 7)) % n_items);
            prob_set_a(p, item, b, 1.0);
        }
    }

    for (int it = 0; it < n_items; it++) {
        p.rhs[it] = 1.0;
    }

    // Extra side budget / synergy conflict constraints
    for (int c = 0; c < 6; c++) {
        int row = n_items + c;
        for (int b = 0; b < nv; b++) {
            ulong r = mem::splitmix64(&rng);
            if ((r % 5) == 0) {
                prob_set_a(p, row, b, 1.0 + (double)(r % 4));
            }
        }
        p.rhs[row] = 6.0 + (double)(c % 3);
    }
}
