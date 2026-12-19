module sc_types;

const int MAX_ROWS = 256;
const int MAX_COLS = 1024;
const int MAX_NNZ  = 16384;

struct SetCoverInstance {
    int n_rows;
    int m_pad; // padded to multiple of 4
    int n_cols;
    int nnz;

    double[MAX_COLS] cost;

    // Column-sparse representation: col_ptr[j]..col_ptr[j+1] -> col_rows[]
    int[MAX_COLS + 1] col_ptr;
    int[MAX_NNZ] col_rows;

    // Row-sparse representation: row_ptr[i]..row_ptr[i+1] -> row_cols[]
    int[MAX_ROWS + 1] row_ptr;
    int[MAX_NNZ] row_cols;
}

struct SetCoverWorkspace {
    SetCoverInstance prob;

    double[MAX_ROWS] u;
    double[MAX_ROWS] best_u;
    double[MAX_COLS] red_cost;
    int[MAX_ROWS] subgrad;
    int[MAX_ROWS] cover_cnt;
    int[MAX_COLS] col_uncov;

    char[MAX_COLS] lag_x;
    char[MAX_COLS] cur_x;
    char[MAX_COLS] best_x;
    char[MAX_COLS] fixed_in;

    double best_primal;
    double best_dual;
    int subgrad_iters;
    int greedy_runs;
    int redundancies_removed;
}

fn void build_row_index(SetCoverInstance* p) {
    int m = p.n_rows;
    int n = p.n_cols;
    p.m_pad = (m + 3) & ~3;

    int[MAX_ROWS] r_cnt;
    for (int i = 0; i < m; i++) r_cnt[i] = 0;
    for (int idx = 0; idx < p.col_ptr[n]; idx++) {
        r_cnt[p.col_rows[idx]]++;
    }

    int[MAX_ROWS] cursor;
    int acc = 0;
    for (int i = 0; i < m; i++) {
        p.row_ptr[i] = acc;
        cursor[i] = acc;
        acc += r_cnt[i];
    }
    p.row_ptr[m] = acc;
    p.nnz = acc;

    for (int j = 0; j < n; j++) {
        for (int idx = p.col_ptr[j]; idx < p.col_ptr[j + 1]; idx++) {
            int r = p.col_rows[idx];
            p.row_cols[cursor[r]++] = j;
        }
    }
}
