module fm_project;
import polyhedron;
import mem;

const int MAX_BOUNDS_PER_LEVEL = 16;

struct LoopLevelBounds {
    int var_idx;
    int lb_count;
    int ub_count;
    polyhedron::AffineRow[MAX_BOUNDS_PER_LEVEL] lbs; // c[var_idx] > 0
    polyhedron::AffineRow[MAX_BOUNDS_PER_LEVEL] ubs; // c[var_idx] < 0
}

struct LoopNestBounds {
    int num_params;
    int num_loops;
    bool empty;
    LoopLevelBounds[polyhedron::MAX_VARS] levels;
}

// Fourier-Motzkin elimination of variable `v` from `src` into `dst`.
fn void project_out_var(polyhedron::Polyhedron* src, int v, polyhedron::Polyhedron* dst) {
    polyhedron::poly_init(dst, src.num_params, src.num_vars - src.num_params);
    dst.empty = src.empty;
    if (src.empty) return;

    int[polyhedron::MAX_ROWS] pos_idx;
    int[polyhedron::MAX_ROWS] neg_idx;
    int pos_cnt = 0;
    int neg_cnt = 0;

    for (int r = 0; r < src.num_rows; r++) {
        long c = src.rows[r].c[v];
        if (c == 0) {
            polyhedron::poly_add_row(dst, &src.rows[r]);
        } else if (c > 0) {
            pos_idx[pos_cnt++] = r;
        } else {
            neg_idx[neg_cnt++] = r;
        }
    }

    for (int pi = 0; pi < pos_cnt; pi++) {
        polyhedron::AffineRow* pr = &src.rows[pos_idx[pi]];
        long a = pr.c[v]; // > 0
        for (int ni = 0; ni < neg_cnt; ni++) {
            polyhedron::AffineRow* nr = &src.rows[neg_idx[ni]];
            long b = -nr.c[v]; // > 0
            long g = mem::gcd64(a, b);
            long ma = b / g;
            long mb = a / g;

            polyhedron::AffineRow comb;
            for (int c = 0; c <= polyhedron::MAX_VARS; c++) {
                comb.c[c] = ma * pr.c[c] + mb * nr.c[c];
            }
            comb.c[v] = 0;
            polyhedron::poly_add_row(dst, &comb);
            if (dst.empty) return;
        }
    }
}

polyhedron::Polyhedron g_fm_cur;
polyhedron::Polyhedron g_fm_next;

// Extract exact loop-nest bounds for variables [num_params .. num_vars-1]
// by Fourier-Motzkin projecting variables from innermost to outermost.
fn void extract_loop_bounds(polyhedron::Polyhedron* poly, LoopNestBounds* out) {
    out.num_params = poly.num_params;
    out.num_loops = poly.num_vars - poly.num_params;
    out.empty = poly.empty;

    g_fm_cur = *poly;

    for (int l = out.num_loops - 1; l >= 0; l--) {
        int v = poly.num_params + l;
        LoopLevelBounds* lvl = &out.levels[l];
        lvl.var_idx = v;
        lvl.lb_count = 0;
        lvl.ub_count = 0;

        for (int r = 0; r < g_fm_cur.num_rows; r++) {
            long cv = g_fm_cur.rows[r].c[v];
            if (cv > 0 && lvl.lb_count < MAX_BOUNDS_PER_LEVEL) {
                lvl.lbs[lvl.lb_count++] = g_fm_cur.rows[r];
            } else if (cv < 0 && lvl.ub_count < MAX_BOUNDS_PER_LEVEL) {
                lvl.ubs[lvl.ub_count++] = g_fm_cur.rows[r];
            }
        }

        if (l > 0) {
            project_out_var(&g_fm_cur, v, &g_fm_next);
            g_fm_cur = g_fm_next;
            if (g_fm_cur.empty) {
                out.empty = true;
                return;
            }
        }
    }
}

// Evaluate lower/upper integer bounds for loop level `l` given current `vals` of params & outer loops.
// Returns (lb, ub, valid).
fn bool eval_level_bounds(LoopLevelBounds* lvl, long* vals, int num_vars_avail, long* out_lb, long* out_ub) {
    if (lvl.lb_count == 0 || lvl.ub_count == 0) {
        *out_lb = 1;
        *out_ub = 0;
        return false;
    }

    long best_lb = -9000000000000000000;
    long best_ub =  9000000000000000000;
    int v = lvl.var_idx;

    for (int i = 0; i < lvl.lb_count; i++) {
        polyhedron::AffineRow* r = &lvl.lbs[i];
        long coeff = r.c[v]; // > 0
        long rest = r.c[polyhedron::MAX_VARS];
        for (int j = 0; j < num_vars_avail && j < v; j++) {
            rest += r.c[j] * vals[j];
        }
        // coeff * x_v + rest >= 0  =>  x_v >= ceil(-rest / coeff)
        long cand = mem::ceil_div(-rest, coeff);
        if (cand > best_lb) best_lb = cand;
    }

    for (int i = 0; i < lvl.ub_count; i++) {
        polyhedron::AffineRow* r = &lvl.ubs[i];
        long neg_coeff = -r.c[v]; // > 0
        long rest = r.c[polyhedron::MAX_VARS];
        for (int j = 0; j < num_vars_avail && j < v; j++) {
            rest += r.c[j] * vals[j];
        }
        // -neg_coeff * x_v + rest >= 0  =>  x_v <= floor(rest / neg_coeff)
        long cand = mem::floor_div(rest, neg_coeff);
        if (cand < best_ub) best_ub = cand;
    }

    *out_lb = best_lb;
    *out_ub = best_ub;
    return best_lb <= best_ub;
}
