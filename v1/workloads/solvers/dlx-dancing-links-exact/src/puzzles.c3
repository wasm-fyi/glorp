module puzzles;

import dlx;

// ---------------------------------------------------------------------------
// 1. N-Queens as Exact Cover (2*n primary + (4*n - 2) secondary diagonal cols)
// ---------------------------------------------------------------------------
fn void build_nqueens(DlxSolver* d, uint n) {
    uint num_prim = 2 * n;
    uint num_sec = 4 * n - 2;
    dlx::init(d, num_prim, num_sec);

    uint row_id = 1;
    for (uint r = 0; r < n; r++) {
        for (uint c = 0; c < n; c++) {
            uint[4] cols;
            cols[0] = r;
            cols[1] = n + c;
            cols[2] = 2 * n + (r + c);
            cols[3] = 2 * n + (2 * n - 1) + (r + (n - 1) - c);
            dlx::add_row(d, row_id++, &cols[0], 4);
        }
    }
}

// ---------------------------------------------------------------------------
// 2. 12 Free Pentominoes Tiling Exact Cover
// ---------------------------------------------------------------------------
struct Point {
    int r;
    int c;
}

// Canonical base shapes of the 12 pentominoes (piece 0 = F)
fn void get_base_pentomino(uint p, Point* out) {
    // 0: F
    if (p == 0) { out[0]={0,1}; out[1]={0,2}; out[2]={1,0}; out[3]={1,1}; out[4]={2,1}; return; }
    // 1: I
    if (p == 1) { out[0]={0,0}; out[1]={1,0}; out[2]={2,0}; out[3]={3,0}; out[4]={4,0}; return; }
    // 2: L
    if (p == 2) { out[0]={0,0}; out[1]={1,0}; out[2]={2,0}; out[3]={3,0}; out[4]={3,1}; return; }
    // 3: N
    if (p == 3) { out[0]={0,1}; out[1]={1,0}; out[2]={1,1}; out[3]={2,0}; out[4]={3,0}; return; }
    // 4: P
    if (p == 4) { out[0]={0,0}; out[1]={0,1}; out[2]={1,0}; out[3]={1,1}; out[4]={2,0}; return; }
    // 5: T
    if (p == 5) { out[0]={0,0}; out[1]={0,1}; out[2]={0,2}; out[3]={1,1}; out[4]={2,1}; return; }
    // 6: U
    if (p == 6) { out[0]={0,0}; out[1]={0,2}; out[2]={1,0}; out[3]={1,1}; out[4]={1,2}; return; }
    // 7: V
    if (p == 7) { out[0]={0,0}; out[1]={1,0}; out[2]={2,0}; out[3]={2,1}; out[4]={2,2}; return; }
    // 8: W
    if (p == 8) { out[0]={0,0}; out[1]={1,0}; out[2]={1,1}; out[3]={2,1}; out[4]={2,2}; return; }
    // 9: X
    if (p == 9) { out[0]={0,1}; out[1]={1,0}; out[2]={1,1}; out[3]={1,2}; out[4]={2,1}; return; }
    // 10: Y
    if (p == 10) { out[0]={0,1}; out[1]={1,0}; out[2]={1,1}; out[3]={2,1}; out[4]={3,1}; return; }
    // 11: Z
    out[0]={0,0}; out[1]={0,1}; out[2]={1,1}; out[3]={2,1}; out[4]={2,2};
}

fn void normalize_shape(Point* pts) {
    int min_r = pts[0].r;
    int min_c = pts[0].c;
    for (uint i = 1; i < 5; i++) {
        if (pts[i].r < min_r) min_r = pts[i].r;
        if (pts[i].c < min_c) min_c = pts[i].c;
    }
    for (uint i = 0; i < 5; i++) {
        pts[i].r -= min_r;
        pts[i].c -= min_c;
    }
    // Sort lexicographically for deduplication
    for (uint i = 0; i < 5; i++) {
        for (uint j = i + 1; j < 5; j++) {
            if (pts[j].r < pts[i].r || (pts[j].r == pts[i].r && pts[j].c < pts[i].c)) {
                Point t = pts[i];
                pts[i] = pts[j];
                pts[j] = t;
            }
        }
    }
}

fn bool shapes_equal(Point* a, Point* b) {
    for (uint i = 0; i < 5; i++) {
        if (a[i].r != b[i].r || a[i].c != b[i].c) return false;
    }
    return true;
}

// symmetry_mode: 1 = rectangular D2 (F limited to 2 rotations, no reflection/180),
//                2 = square D4 (F limited to 1 fixed orientation)
fn void build_pentomino_board(DlxSolver* d, uint rows, uint cols, bool hole_center, uint sym_mode) {
    int[8 * 8] cell_col;
    uint active_cells = 0;
    for (uint r = 0; r < rows; r++) {
        for (uint c = 0; c < cols; c++) {
            bool hole = hole_center && (r == 3 || r == 4) && (c == 3 || c == 4);
            if (hole) {
                cell_col[r * cols + c] = -1;
            } else {
                cell_col[r * cols + c] = (int)(12 + active_cells);
                active_cells++;
            }
        }
    }

    dlx::init(d, 12 + active_cells, 0);

    uint row_id = 1;
    for (uint p = 0; p < 12; p++) {
        Point[5] base;
        get_base_pentomino(p, &base[0]);

        Point[5][8] uniq;
        uint ucount = 0;

        uint max_orient = 8;
        if (p == 0 && sym_mode == 1) max_orient = 2; // D2 symmetry break: {rot0, rot90}
        if (p == 0 && sym_mode == 2) max_orient = 1; // D4 symmetry break: {rot0}

        for (uint o = 0; o < max_orient; o++) {
            Point[5] cur;
            for (uint i = 0; i < 5; i++) {
                int x = base[i].r;
                int y = base[i].c;
                if ((o & 4) != 0) y = -y; // reflection
                uint rot = o & 3;
                int rx = x;
                int ry = y;
                if (rot == 1) { rx = y; ry = -x; }
                else if (rot == 2) { rx = -x; ry = -y; }
                else if (rot == 3) { rx = -y; ry = x; }
                cur[i] = { rx, ry };
            }
            normalize_shape(&cur[0]);
            bool dup = false;
            for (uint k = 0; k < ucount; k++) {
                if (shapes_equal(&uniq[k][0], &cur[0])) { dup = true; break; }
            }
            if (!dup) {
                for (uint i = 0; i < 5; i++) uniq[ucount][i] = cur[i];
                ucount++;
            }
        }

        for (uint u = 0; u < ucount; u++) {
            int max_r = 0;
            int max_c = 0;
            for (uint i = 0; i < 5; i++) {
                if (uniq[u][i].r > max_r) max_r = uniq[u][i].r;
                if (uniq[u][i].c > max_c) max_c = uniq[u][i].c;
            }
            for (int r0 = 0; r0 + max_r < (int)rows; r0++) {
                for (int c0 = 0; c0 + max_c < (int)cols; c0++) {
                    bool ok = true;
                    uint[6] row_cols;
                    row_cols[0] = p;
                    for (uint i = 0; i < 5; i++) {
                        int rr = r0 + uniq[u][i].r;
                        int cc = c0 + uniq[u][i].c;
                        int cid = cell_col[(uint)rr * cols + (uint)cc];
                        if (cid < 0) { ok = false; break; }
                        row_cols[1 + i] = (uint)cid;
                    }
                    if (ok) {
                        dlx::add_row(d, row_id++, &row_cols[0], 6);
                    }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 3. 9x9 Sudoku as 324-column Exact Cover
// ---------------------------------------------------------------------------
fn void build_sudoku(DlxSolver* d, char* puzzle81) {
    dlx::init(d, 324, 0);
    uint row_id = 1;
    for (uint r = 0; r < 9; r++) {
        for (uint c = 0; c < 9; c++) {
            char ch = puzzle81[r * 9 + c];
            uint b = (r / 3) * 3 + (c / 3);
            uint d_lo = 0;
            uint d_hi = 8;
            if (ch >= '1' && ch <= '9') {
                d_lo = (uint)(ch - '1');
                d_hi = d_lo;
            }
            for (uint dig = d_lo; dig <= d_hi; dig++) {
                uint[4] cols;
                cols[0] = r * 9 + c;                  // cell constraint
                cols[1] = 81 + r * 9 + dig;           // row-digit
                cols[2] = 162 + c * 9 + dig;          // col-digit
                cols[3] = 243 + b * 9 + dig;          // box-digit
                dlx::add_row(d, row_id++, &cols[0], 4);
            }
        }
    }
}
