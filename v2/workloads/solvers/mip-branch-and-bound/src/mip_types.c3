module mip_types;

const int MAX_VARS = 40;
const int MAX_CONS = 40;
const int MAX_COLS = 80; // MAX_VARS decision + MAX_CONS slacks
const int MAX_NODES = 1024;
const int MAX_HEAP = 1024;

const char STAT_BASIC = 0;
const char STAT_LOWER = 1;
const char STAT_UPPER = 2;

const int LP_OPTIMAL = 0;
const int LP_INFEASIBLE = 1;
const int LP_UNBOUNDED = 2;
const int LP_ITER_LIMIT = 3;
const int LP_NUMERICAL = 4;

const double INF_BOUND = 1.0e12;
const double FEAS_TOL = 1.0e-7;
const double DUAL_TOL = 1.0e-7;
const double INT_TOL = 1.0e-5;
const double PIVOT_TOL = 1.0e-8;

// 0-1 MILP in standard inequality form:
//   minimize   sum_{j=0..n_vars-1} c[j] * x[j]
//   subject to sum_{j=0..n_vars-1} A[i][j] * x[j] + s[i] == b[i],  i = 0..n_cons-1
//              lb[j] <= x[j] <= ub[j]   (for binary vars: 0 <= x[j] <= 1)
//              0 <= s[i] <= (is_eq[i] ? 0 : INF_BOUND)
struct MipProblem {
    int n_vars;
    int n_cons;
    int n_cols; // n_vars + n_cons
    double[MAX_COLS] obj;
    // Column-major constraint matrix A: col j has length n_cons at a_col[j * MAX_CONS + i]
    double[MAX_COLS * MAX_CONS] a_col;
    // Row-major copy for fast probing / feasibility checks: a_row[i * MAX_VARS + j]
    double[MAX_CONS * MAX_VARS] a_row;
    double[MAX_CONS] rhs;
    char[MAX_CONS] is_eq;
    char[MAX_VARS] is_binary;
    double[MAX_COLS] orig_lb;
    double[MAX_COLS] orig_ub;
}

// Compact warm-start basis snapshot stored per B&B node
struct BasisSnapshot {
    char[MAX_CONS] basis;      // basic variable index for row r
    char[MAX_COLS] status;     // STAT_BASIC, STAT_LOWER, STAT_UPPER
    char[MAX_VARS] var_lb;     // 0 or 1 for binary variables
    char[MAX_VARS] var_ub;     // 0 or 1 for binary variables
}

// Live Revised Dual Simplex workspace
struct DualSimplex {
    int m; // n_cons
    int n; // n_cols
    double[MAX_CONS * MAX_CONS] b_inv; // m x m inverse basis matrix (row-major)
    int[MAX_CONS] basis;               // basis[r] = column index basic in row r
    char[MAX_COLS] status;             // STAT_BASIC, STAT_LOWER, STAT_UPPER
    double[MAX_COLS] lb;
    double[MAX_COLS] ub;
    double[MAX_COLS] x;                // primal values for all columns
    double[MAX_COLS] rc;               // reduced costs c_j - pi^T A_j
    double[MAX_CONS] pi;               // dual multipliers c_B^T B^-1
    double[MAX_COLS] alpha;            // tableau pivot row e_r^T B^-1 A
    double[MAX_CONS] d_col;            // pivot column B^-1 A_q
    double[MAX_CONS] rhs_eff;          // b - sum_{j in N} A_j x_j
    double[MAX_COLS] work_obj;         // active objective (allows feasibility pump override)
    double obj_val;
    int pivots_since_refact;
    int total_pivots;
}

// Pseudocost statistics for strong branching & reliable branching
struct Pseudocosts {
    double[MAX_VARS] down_sum;
    double[MAX_VARS] up_sum;
    int[MAX_VARS] down_cnt;
    int[MAX_VARS] up_cnt;
    double avg_down;
    double avg_up;
}

// Branch-and-Bound tree node
struct BbNode {
    BasisSnapshot snap;
    double lower_bound;
    int depth;
    int parent_branch_var;
    int parent_branch_dir;
    int active;
}

// Min-heap of indices into BbNode pool ordered by lower_bound
struct NodeHeap {
    int[MAX_HEAP] heap;
    int size;
    int[MAX_NODES] free_stack;
    int free_top;
}

struct MipStats {
    int nodes_processed;
    int nodes_pruned_bound;
    int nodes_pruned_infeas;
    int total_lp_pivots;
    int strong_branch_probes;
    int probe_fixings;
    int rc_fixings;
    int fp_iterations;
    int fp_solutions;
    int incumbent_updates;
    int optimal_proved;
}

struct MipWorkspace {
    MipProblem prob;
    DualSimplex lp;
    DualSimplex probe_lp; // scratch LP for strong branching & feasibility pump
    Pseudocosts pcost;
    BbNode[MAX_NODES] nodes;
    NodeHeap pq;
    MipStats stats;

    // Best incumbent integer solution
    int has_incumbent;
    double best_obj;
    double best_bound;
    double[MAX_VARS] best_x;

    // Probing & conflict tightening scratch
    char[MAX_VARS] root_lb;
    char[MAX_VARS] root_ub;

    // Feasibility pump scratch
    char[MAX_VARS] fp_target;
    char[MAX_VARS] fp_prev;
    ulong rng_state;
}
