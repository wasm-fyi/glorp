module matrix;
import types;
import pattern;

extern(C) @nogc nothrow:

enum int MAX_ROWS = 48;
enum int MAX_COLS = 10;

struct PatMatrix {
    int n_rows;
    int n_cols;
    int[MAX_COLS] col_types;
    int[MAX_COLS][MAX_ROWS] rows;
}

struct PatVec {
    int n_cols;
    int[MAX_COLS] col_types;
    int[MAX_COLS] pats;
}

struct HeadCtorSet {
    int[32] tags;
    int[32] arities;
    bool[32] is_lit;
    int count;
    bool complete;
}

private void add_head_ctor(HeadCtorSet* s, int tag, int arity, bool is_lit) {
    for (int i = 0; i < s.count; i++) {
        if (s.tags[i] == tag && s.is_lit[i] == is_lit) return;
    }
    if (s.count < 32) {
        s.tags[s.count] = tag;
        s.arities[s.count] = arity;
        s.is_lit[s.count] = is_lit;
        s.count++;
    }
}

private void scan_pat_heads(const(PatArena)* a, int pid, HeadCtorSet* s) {
    const(PatNode)* n = &a.nodes[pid];
    if (n.kind == PatKind.Ctor) {
        add_head_ctor(s, n.tag_or_val, n.arity, false);
    } else if (n.kind == PatKind.IntLit) {
        add_head_ctor(s, n.tag_or_val, 0, true);
    } else if (n.kind == PatKind.Or) {
        scan_pat_heads(a, n.args[0], s);
        scan_pat_heads(a, n.args[1], s);
    }
}

void collect_head_ctors(const(TypeRegistry)* reg, const(PatArena)* a, const(PatMatrix)* m, HeadCtorSet* out_set) {
    out_set.count = 0;
    out_set.complete = false;
    if (m.n_cols <= 0) return;

    for (int r = 0; r < m.n_rows; r++) {
        scan_pat_heads(a, m.rows[r][0], out_set);
    }

    int tid = m.col_types[0];
    if (tid >= 0 && tid < reg.num_types) {
        const(TypeDef)* td = &reg.defs[tid];
        if (!td.is_open && out_set.count == td.num_ctors) {
            out_set.complete = true;
        }
    }
}

private void specialize_row(const(PatArena)* a, int p0, const(int)* rest, int rest_cols,
                            int target_tag, int arity, bool match_lit, PatMatrix* dst) {
    if (dst.n_rows >= MAX_ROWS) return;
    const(PatNode)* n = &a.nodes[p0];

    if (n.kind == PatKind.Wild) {
        int r = dst.n_rows++;
        for (int i = 0; i < arity; i++) dst.rows[r][i] = a.wild_id;
        for (int j = 0; j < rest_cols; j++) dst.rows[r][arity + j] = rest[j];
    } else if (!match_lit && n.kind == PatKind.Ctor && n.tag_or_val == target_tag) {
        int r = dst.n_rows++;
        for (int i = 0; i < arity; i++) dst.rows[r][i] = n.args[i];
        for (int j = 0; j < rest_cols; j++) dst.rows[r][arity + j] = rest[j];
    } else if (match_lit && n.kind == PatKind.IntLit && n.tag_or_val == target_tag) {
        int r = dst.n_rows++;
        for (int j = 0; j < rest_cols; j++) dst.rows[r][j] = rest[j];
    } else if (n.kind == PatKind.Or) {
        specialize_row(a, n.args[0], rest, rest_cols, target_tag, arity, match_lit, dst);
        specialize_row(a, n.args[1], rest, rest_cols, target_tag, arity, match_lit, dst);
    }
}

void specialize_matrix(const(TypeRegistry)* reg, const(PatArena)* a, const(PatMatrix)* src,
                       int ctor_tag, int arity, bool is_lit, PatMatrix* dst) {
    dst.n_rows = 0;
    int rest_cols = src.n_cols - 1;
    int new_cols = arity + rest_cols;
    if (new_cols > MAX_COLS) new_cols = MAX_COLS;
    dst.n_cols = new_cols;

    int col0_type = src.col_types[0];
    if (!is_lit && arity > 0) {
        const(CtorDef)* cd = get_ctor(reg, col0_type, ctor_tag);
        for (int i = 0; i < arity && i < new_cols; i++) {
            dst.col_types[i] = cd !is null ? cd.arg_types[i] : TypeId.Int;
        }
    }
    for (int j = 0; j < rest_cols && (arity + j) < new_cols; j++) {
        dst.col_types[arity + j] = src.col_types[1 + j];
    }

    for (int r = 0; r < src.n_rows; r++) {
        specialize_row(a, src.rows[r][0], &src.rows[r][1], rest_cols, ctor_tag, arity, is_lit, dst);
    }
}

private void default_row(const(PatArena)* a, int p0, const(int)* rest, int rest_cols, PatMatrix* dst) {
    if (dst.n_rows >= MAX_ROWS) return;
    const(PatNode)* n = &a.nodes[p0];
    if (n.kind == PatKind.Wild) {
        int r = dst.n_rows++;
        for (int j = 0; j < rest_cols; j++) dst.rows[r][j] = rest[j];
    } else if (n.kind == PatKind.Or) {
        default_row(a, n.args[0], rest, rest_cols, dst);
        default_row(a, n.args[1], rest, rest_cols, dst);
    }
}

void default_matrix(const(PatArena)* a, const(PatMatrix)* src, PatMatrix* dst) {
    dst.n_rows = 0;
    int rest_cols = src.n_cols - 1;
    dst.n_cols = rest_cols;
    for (int j = 0; j < rest_cols; j++) {
        dst.col_types[j] = src.col_types[1 + j];
    }
    for (int r = 0; r < src.n_rows; r++) {
        default_row(a, src.rows[r][0], &src.rows[r][1], rest_cols, dst);
    }
}
