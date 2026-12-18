module maranget;
import types;
import pattern;
import matrix;

extern(C) @nogc nothrow:

enum int MAX_WITNESSES = 12;
enum int MAX_DEPTH = 24;

private __gshared PatMatrix[MAX_DEPTH] g_mat_pool;
private __gshared PatMatrix g_prefix_buf;

struct MatchReport {
    bool is_exhaustive;
    bool invalid;
    int redundant_count;
    ulong redundant_mask;
    int witness_count;
    int[MAX_WITNESSES] witnesses;
}

/*
 * Maranget's U(P, q) usefulness predicate:
 * Returns true iff pattern vector q is useful with respect to matrix P
 * (i.e. there exists a value matched by q that is not matched by any row of P).
 */
bool is_useful(const(TypeRegistry)* reg, const(PatArena)* a, const(PatMatrix)* p, const(PatVec)* q, int depth = 0) {
    if (p.n_cols == 0) {
        return p.n_rows == 0;
    }
    if (p.n_rows == 0) {
        return true;
    }
    if (depth >= MAX_DEPTH) {
        return false;
    }

    int q0 = q.pats[0];
    const(PatNode)* qn = &a.nodes[q0];

    if (qn.kind == PatKind.Ctor) {
        PatMatrix* sp = &g_mat_pool[depth];
        specialize_matrix(reg, a, p, qn.tag_or_val, qn.arity, false, sp);

        PatVec sq;
        sq.n_cols = qn.arity + (q.n_cols - 1);
        for (int i = 0; i < qn.arity; i++) {
            sq.col_types[i] = sp.col_types[i];
            sq.pats[i] = qn.args[i];
        }
        for (int j = 0; j < q.n_cols - 1; j++) {
            sq.col_types[qn.arity + j] = q.col_types[1 + j];
            sq.pats[qn.arity + j] = q.pats[1 + j];
        }
        return is_useful(reg, a, sp, &sq, depth + 1);
    }

    if (qn.kind == PatKind.IntLit) {
        PatMatrix* sp = &g_mat_pool[depth];
        specialize_matrix(reg, a, p, qn.tag_or_val, 0, true, sp);

        PatVec sq;
        sq.n_cols = q.n_cols - 1;
        for (int j = 0; j < sq.n_cols; j++) {
            sq.col_types[j] = q.col_types[1 + j];
            sq.pats[j] = q.pats[1 + j];
        }
        return is_useful(reg, a, sp, &sq, depth + 1);
    }

    if (qn.kind == PatKind.Or) {
        PatVec q_left = *q;
        q_left.pats[0] = qn.args[0];
        if (is_useful(reg, a, p, &q_left, depth)) return true;
        PatVec q_right = *q;
        q_right.pats[0] = qn.args[1];
        return is_useful(reg, a, p, &q_right, depth);
    }

    // q0 is Wild
    HeadCtorSet heads;
    collect_head_ctors(reg, a, p, &heads);

    if (heads.complete) {
        int tid = p.col_types[0];
        const(TypeDef)* td = &reg.defs[tid];
        for (int c = 0; c < td.num_ctors; c++) {
            const(CtorDef)* cd = &td.ctors[c];
            PatMatrix* sp = &g_mat_pool[depth];
            specialize_matrix(reg, a, p, cd.tag, cd.arity, false, sp);

            PatVec sq;
            sq.n_cols = cd.arity + (q.n_cols - 1);
            for (int i = 0; i < cd.arity; i++) {
                sq.col_types[i] = cd.arg_types[i];
                sq.pats[i] = a.wild_id;
            }
            for (int j = 0; j < q.n_cols - 1; j++) {
                sq.col_types[cd.arity + j] = q.col_types[1 + j];
                sq.pats[cd.arity + j] = q.pats[1 + j];
            }
            if (is_useful(reg, a, sp, &sq, depth + 1)) return true;
        }
        return false;
    } else {
        PatMatrix* dp = &g_mat_pool[depth];
        default_matrix(a, p, dp);

        PatVec dq;
        dq.n_cols = q.n_cols - 1;
        for (int j = 0; j < dq.n_cols; j++) {
            dq.col_types[j] = q.col_types[1 + j];
            dq.pats[j] = q.pats[1 + j];
        }
        return is_useful(reg, a, dp, &dq, depth + 1);
    }
}

/*
 * Maranget's I(P, n) missing-witness counterexample builder:
 * Constructs a minimal concrete unmatched pattern vector if P is non-exhaustive.
 */
bool find_missing_witness(const(TypeRegistry)* reg, PatArena* a, const(PatMatrix)* p, PatVec* out_w, int depth = 0) {
    if (p.n_cols == 0) {
        out_w.n_cols = 0;
        return p.n_rows == 0;
    }
    if (p.n_rows == 0) {
        out_w.n_cols = p.n_cols;
        for (int j = 0; j < p.n_cols; j++) {
            out_w.col_types[j] = p.col_types[j];
            out_w.pats[j] = a.wild_id;
        }
        return true;
    }
    if (depth >= MAX_DEPTH) {
        return false;
    }

    HeadCtorSet heads;
    collect_head_ctors(reg, a, p, &heads);

    if (heads.complete) {
        int tid = p.col_types[0];
        const(TypeDef)* td = &reg.defs[tid];
        for (int c = 0; c < td.num_ctors; c++) {
            const(CtorDef)* cd = &td.ctors[c];
            PatMatrix* sp = &g_mat_pool[depth];
            specialize_matrix(reg, a, p, cd.tag, cd.arity, false, sp);
            PatVec sub_w;
            if (find_missing_witness(reg, a, sp, &sub_w, depth + 1)) {
                out_w.n_cols = p.n_cols;
                for (int j = 0; j < p.n_cols; j++) out_w.col_types[j] = p.col_types[j];
                int[MAX_ARITY] args = [-1, -1, -1, -1];
                for (int i = 0; i < cd.arity; i++) args[i] = sub_w.pats[i];
                out_w.pats[0] = pat_ctor(a, tid, cd.tag, cd.arity, args[0], args[1], args[2], args[3]);
                for (int j = 0; j < p.n_cols - 1; j++) {
                    out_w.pats[1 + j] = sub_w.pats[cd.arity + j];
                }
                return true;
            }
        }
        return false;
    } else {
        PatMatrix* dp = &g_mat_pool[depth];
        default_matrix(a, p, dp);
        PatVec rest_w;
        if (!find_missing_witness(reg, a, dp, &rest_w, depth + 1)) {
            return false;
        }

        out_w.n_cols = p.n_cols;
        for (int j = 0; j < p.n_cols; j++) out_w.col_types[j] = p.col_types[j];
        for (int j = 0; j < p.n_cols - 1; j++) out_w.pats[1 + j] = rest_w.pats[j];

        int tid = p.col_types[0];
        const(TypeDef)* td = &reg.defs[tid];
        if (heads.count == 0) {
            out_w.pats[0] = a.wild_id;
        } else if (!td.is_open) {
            // Find first missing constructor of finite algebraic type
            int chosen = -1;
            for (int c = 0; c < td.num_ctors; c++) {
                bool seen = false;
                for (int h = 0; h < heads.count; h++) {
                    if (!heads.is_lit[h] && heads.tags[h] == td.ctors[c].tag) {
                        seen = true;
                        break;
                    }
                }
                if (!seen) { chosen = c; break; }
            }
            if (chosen < 0) {
                out_w.pats[0] = a.wild_id;
            } else {
                const(CtorDef)* cd = &td.ctors[chosen];
                int[MAX_ARITY] args = [-1, -1, -1, -1];
                for (int i = 0; i < cd.arity; i++) args[i] = a.wild_id;
                out_w.pats[0] = pat_ctor(a, tid, cd.tag, cd.arity, args[0], args[1], args[2], args[3]);
            }
        } else {
            // Open Int type: find smallest non-negative literal not in heads
            int k = 0;
            while (k < 64) {
                bool seen = false;
                for (int h = 0; h < heads.count; h++) {
                    if (heads.is_lit[h] && heads.tags[h] == k) { seen = true; break; }
                }
                if (!seen) break;
                k++;
            }
            out_w.pats[0] = pat_lit(a, k);
        }
        return true;
    }
}

MatchReport analyze_match(const(TypeRegistry)* reg, PatArena* a, int type_id, const(int)* arms, int n_arms) {
    MatchReport rep;
    rep.is_exhaustive = true;
    rep.invalid = false;
    rep.redundant_count = 0;
    rep.redundant_mask = 0;
    rep.witness_count = 0;

    PatMatrix* prefix = &g_prefix_buf;
    prefix.n_rows = 0;
    prefix.n_cols = 1;
    prefix.col_types[0] = type_id;

    // Step 1: check redundancy of each arm in order against preceding arms P[0..i-1]
    for (int i = 0; i < n_arms; i++) {
        PatVec q;
        q.n_cols = 1;
        q.col_types[0] = type_id;
        q.pats[0] = arms[i];

        bool useful = is_useful(reg, a, prefix, &q, 0);
        if (!useful) {
            rep.redundant_count++;
            if (i < 64) rep.redundant_mask |= (1UL << i);
        }
        if (prefix.n_rows < MAX_ROWS) {
            prefix.rows[prefix.n_rows++][0] = arms[i];
        }
    }

    // Step 2: check exhaustiveness and enumerate up to MAX_WITNESSES distinct missing witnesses
    PatVec w;
    while (rep.witness_count < MAX_WITNESSES && find_missing_witness(reg, a, prefix, &w, 0)) {
        rep.is_exhaustive = false;
        int wpat = w.pats[0];
        // Self-verify: discovered witness MUST be useful against current prefix!
        PatVec qchk;
        qchk.n_cols = 1;
        qchk.col_types[0] = type_id;
        qchk.pats[0] = wpat;
        if (!is_useful(reg, a, prefix, &qchk, 0)) {
            rep.invalid = true;
            return rep;
        }
        rep.witnesses[rep.witness_count++] = wpat;
        if (prefix.n_rows >= MAX_ROWS) break;
        prefix.rows[prefix.n_rows++][0] = wpat;
    }

    return rep;
}
