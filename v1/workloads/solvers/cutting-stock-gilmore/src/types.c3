module types;

const uint MAX_ITEMS = 48;
const uint MAX_PATTERNS = 640;
const uint MAX_LEN = 3200;

struct CutStockInstance {
    uint stock_len;
    uint m;
    uint[MAX_ITEMS] widths;
    uint[MAX_ITEMS] demands;
}

struct CutStockWorkspace {
    // Pattern pool: col p has pattern_mat[p * MAX_ITEMS + i] copies of item i.
    // Pattern indices 0 .. m-1: initial diagonal patterns.
    // Pattern indices m .. num_patterns-1: generated knapsack patterns.
    // Surplus columns are encoded virtually as col_id = MAX_PATTERNS + i (column = -e_i, cost = 0).
    uint[MAX_PATTERNS * MAX_ITEMS] pat_mat;
    uint num_patterns;

    // Revised Simplex state for m x m basis
    uint[MAX_ITEMS] basis;      // col_id for basic row r
    double[MAX_ITEMS] x_b;      // basic variable values
    double[MAX_ITEMS] duals;    // shadow prices pi_i
    double[MAX_ITEMS * MAX_ITEMS] b_inv;   // m x m basis inverse
    double[MAX_ITEMS * MAX_ITEMS] lu_tmp;  // scratch m x m for refactorization
    double[MAX_ITEMS] col_u;    // entering column B^-1 * a

    // Unbounded Knapsack DP buffers
    double[MAX_LEN + 1] kp_dp;
    int[MAX_LEN + 1] kp_choice;
    uint[MAX_ITEMS] cand_pat;

    // Integer rounding & residual completion buffers
    uint[MAX_ITEMS] rem_demand;
    uint[MAX_ITEMS] order_idx;
    uint[MAX_ITEMS] pat_counts; // integer rolls for patterns 0..num_patterns-1? stored in res_rolls
    uint[MAX_PATTERNS] int_rolls;
}

struct CutStockResult {
    ulong lp_rolls_scaled; // round(z_LP * 10000)
    uint ip_rolls;
    uint trim_waste;
    uint patterns_generated;
    uint simplex_pivots;
    bool verified;
}

fn double fabs_d(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn uint floor_d(double x) @inline {
    if (x <= 0.0) return 0;
    return (uint)x;
}
