module polyhedron;
import mem;

const int MAX_VARS = 10; // iterators + parameters (up to 6 iterators + 4 params)
const int MAX_ROWS = 64;

// Represents: sum_{j=0..num_vars-1} c[j] * x_j + c[MAX_VARS] >= 0
struct AffineRow {
    long[MAX_VARS + 1] c;
}

struct Polyhedron {
    int num_vars;   // total variables: [0 .. num_params-1] are params, [num_params .. num_vars-1] are loops
    int num_params;
    int num_rows;
    bool empty;
    AffineRow[MAX_ROWS] rows;
}

struct UnimodularMat {
    int dim;
    long[6][6] m;
    long[6][6] inv;
}

fn void poly_init(Polyhedron* p, int num_params, int num_loops) {
    p.num_params = num_params;
    p.num_vars = num_params + num_loops;
    p.num_rows = 0;
    p.empty = false;
    for (int r = 0; r < MAX_ROWS; r++) {
        for (int c = 0; c <= MAX_VARS; c++) {
            p.rows[r].c[c] = 0;
        }
    }
}

fn void row_normalize(AffineRow* row, int num_vars) {
    long g = 0;
    for (int i = 0; i < num_vars; i++) {
        if (row.c[i] != 0) {
            g = (g == 0) ? mem::abs64(row.c[i]) : mem::gcd64(g, row.c[i]);
        }
    }
    if (g > 1) {
        for (int i = 0; i < num_vars; i++) {
            row.c[i] /= g;
        }
        row.c[MAX_VARS] = mem::floor_div(row.c[MAX_VARS], g);
    }
}

fn bool poly_add_row(Polyhedron* p, AffineRow* r) {
    AffineRow norm = *r;
    row_normalize(&norm, p.num_vars);

    bool all_zero = true;
    for (int i = 0; i < p.num_vars; i++) {
        if (norm.c[i] != 0) {
            all_zero = false;
            break;
        }
    }
    if (all_zero) {
        if (norm.c[MAX_VARS] < 0) {
            p.empty = true;
        }
        return false;
    }

    // Subsumption check against existing parallel rows (same variable coeffs)
    for (int k = 0; k < p.num_rows; k++) {
        bool same_dir = true;
        for (int i = 0; i < p.num_vars; i++) {
            if (p.rows[k].c[i] != norm.c[i]) {
                same_dir = false;
                break;
            }
        }
        if (same_dir) {
            // Keep tighter lower constant: x + c_new >= 0 is tighter than x + c_old >= 0 iff c_new < c_old
            if (norm.c[MAX_VARS] < p.rows[k].c[MAX_VARS]) {
                p.rows[k].c[MAX_VARS] = norm.c[MAX_VARS];
            }
            return true;
        }
    }

    if (p.num_rows >= MAX_ROWS) return false;
    p.rows[p.num_rows++] = norm;
    return true;
}

// Invert a 2x2 or 3x3 integer unimodular matrix (|det| == 1)
fn bool invert_unimodular(UnimodularMat* u) {
    int n = u.dim;
    for (int i = 0; i < 6; i++) {
        for (int j = 0; j < 6; j++) {
            u.inv[i][j] = (i == j) ? 1 : 0;
        }
    }
    if (n == 2) {
        long det = u.m[0][0] * u.m[1][1] - u.m[0][1] * u.m[1][0];
        if (det != 1 && det != -1) return false;
        u.inv[0][0] =  u.m[1][1] * det;
        u.inv[0][1] = -u.m[0][1] * det;
        u.inv[1][0] = -u.m[1][0] * det;
        u.inv[1][1] =  u.m[0][0] * det;
        return true;
    } else if (n == 3) {
        long c00 =  (u.m[1][1] * u.m[2][2] - u.m[1][2] * u.m[2][1]);
        long c01 = -(u.m[1][0] * u.m[2][2] - u.m[1][2] * u.m[2][0]);
        long c02 =  (u.m[1][0] * u.m[2][1] - u.m[1][1] * u.m[2][0]);
        long det = u.m[0][0] * c00 + u.m[0][1] * c01 + u.m[0][2] * c02;
        if (det != 1 && det != -1) return false;
        u.inv[0][0] = c00 * det;
        u.inv[1][0] = c01 * det;
        u.inv[2][0] = c02 * det;
        u.inv[0][1] = -(u.m[0][1] * u.m[2][2] - u.m[0][2] * u.m[2][1]) * det;
        u.inv[1][1] =  (u.m[0][0] * u.m[2][2] - u.m[0][2] * u.m[2][0]) * det;
        u.inv[2][1] = -(u.m[0][0] * u.m[2][1] - u.m[0][1] * u.m[2][0]) * det;
        u.inv[0][2] =  (u.m[0][1] * u.m[1][2] - u.m[0][2] * u.m[1][1]) * det;
        u.inv[1][2] = -(u.m[0][0] * u.m[1][2] - u.m[0][2] * u.m[1][0]) * det;
        u.inv[2][2] =  (u.m[0][0] * u.m[1][1] - u.m[0][1] * u.m[1][0]) * det;
        return true;
    }
    return false;
}

// Transform loop variables x' = U * x => x = U^{-1} * x'.
// Row a^T x + c >= 0 becomes (a^T U^{-1}) x' + c >= 0.
fn void apply_unimodular(Polyhedron* src, UnimodularMat* u, Polyhedron* dst) {
    int np = src.num_params;
    int nl = src.num_vars - np;
    poly_init(dst, np, nl);
    for (int r = 0; r < src.num_rows; r++) {
        AffineRow nr;
        for (int c = 0; c <= MAX_VARS; c++) nr.c[c] = 0;
        // Copy parameter coeffs unchanged
        for (int p = 0; p < np; p++) {
            nr.c[p] = src.rows[r].c[p];
        }
        nr.c[MAX_VARS] = src.rows[r].c[MAX_VARS];
        // Multiply loop coeffs by U^{-1}
        for (int j = 0; j < nl; j++) {
            long sum = 0;
            for (int i = 0; i < nl; i++) {
                sum += src.rows[r].c[np + i] * u.inv[i][j];
            }
            nr.c[np + j] = sum;
        }
        poly_add_row(dst, &nr);
    }
}

// Tile the loops of `src` into [params | t_0..t_{k-1} | x_0..x_{k-1}].
// Adds B_i * t_i <= x_i <= B_i * t_i + B_i - 1 for each tiled loop i.
fn void apply_tiling(Polyhedron* src, int* tile_sizes, Polyhedron* dst) {
    int np = src.num_params;
    int nl = src.num_vars - np;
    poly_init(dst, np, nl * 2);

    // Copy original constraints, shifting loop vars from [np .. np+nl-1] to [np+nl .. np+2*nl-1]
    for (int r = 0; r < src.num_rows; r++) {
        AffineRow nr;
        for (int c = 0; c <= MAX_VARS; c++) nr.c[c] = 0;
        for (int p = 0; p < np; p++) nr.c[p] = src.rows[r].c[p];
        for (int i = 0; i < nl; i++) nr.c[np + nl + i] = src.rows[r].c[np + i];
        nr.c[MAX_VARS] = src.rows[r].c[MAX_VARS];
        poly_add_row(dst, &nr);
    }

    // Add tiling inequalities for each loop i
    for (int i = 0; i < nl; i++) {
        long b = (long)tile_sizes[i];
        int t_col = np + i;
        int x_col = np + nl + i;

        // x_i - B * t_i >= 0
        AffineRow lb;
        for (int c = 0; c <= MAX_VARS; c++) lb.c[c] = 0;
        lb.c[x_col] = 1;
        lb.c[t_col] = -b;
        poly_add_row(dst, &lb);

        // -x_i + B * t_i + (B - 1) >= 0
        AffineRow ub;
        for (int c = 0; c <= MAX_VARS; c++) ub.c[c] = 0;
        ub.c[x_col] = -1;
        ub.c[t_col] = b;
        ub.c[MAX_VARS] = b - 1;
        poly_add_row(dst, &ub);
    }
}
