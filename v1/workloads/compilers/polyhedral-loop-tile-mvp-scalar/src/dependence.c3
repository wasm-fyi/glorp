module dependence;
import polyhedron;

const int MAX_DEPS = 16;

struct DepVector {
    int dim;
    long[6] d;
}

struct DepSystem {
    int count;
    DepVector[MAX_DEPS] vecs;
}

fn void dep_init(DepSystem* ds) {
    ds.count = 0;
}

fn void dep_add(DepSystem* ds, int dim, long* d) {
    if (ds.count >= MAX_DEPS) return;
    DepVector* dv = &ds.vecs[ds.count++];
    dv.dim = dim;
    for (int i = 0; i < dim; i++) dv.d[i] = d[i];
}

// Check if vector d is lexicographically positive (first non-zero component > 0)
fn bool is_lex_positive(long* d, int dim) {
    for (int i = 0; i < dim; i++) {
        if (d[i] > 0) return true;
        if (d[i] < 0) return false;
    }
    return false;
}

// Transform dependence vectors by unimodular matrix U: d' = U * d.
// Verify:
//   1. All transformed dependence vectors remain lexicographically positive (schedule legality).
//   2. All components of d' are >= 0 (rectangular tiling legality: permutable / fully-permutable band!).
fn bool check_tiling_legality(DepSystem* ds, polyhedron::UnimodularMat* u, bool* out_lex_ok, bool* out_tile_ok) {
    bool lex_ok = true;
    bool tile_ok = true;
    for (int k = 0; k < ds.count; k++) {
        DepVector* dv = &ds.vecs[k];
        long[6] dp;
        for (int i = 0; i < u.dim; i++) {
            long sum = 0;
            for (int j = 0; j < dv.dim; j++) {
                sum += u.m[i][j] * dv.d[j];
            }
            dp[i] = sum;
        }
        if (!is_lex_positive(&dp[0], u.dim)) {
            lex_ok = false;
        }
        for (int i = 0; i < u.dim; i++) {
            if (dp[i] < 0) {
                tile_ok = false;
            }
        }
    }
    *out_lex_ok = lex_ok;
    *out_tile_ok = tile_ok;
    return lex_ok && tile_ok;
}
