module freevars;

import ir;

extern(C) @nogc nothrow:

struct VarBitset {
    ulong[4] w; // 256 bits

    @nogc nothrow:

    void clear() {
        w[0] = 0; w[1] = 0; w[2] = 0; w[3] = 0;
    }

    void set(uint v) {
        if (v < MAX_VARS) {
            w[v >> 6] |= (1UL << (v & 63U));
        }
    }

    void unset(uint v) {
        if (v < MAX_VARS) {
            w[v >> 6] &= ~(1UL << (v & 63U));
        }
    }

    bool test(uint v) const {
        if (v >= MAX_VARS) return false;
        return (w[v >> 6] & (1UL << (v & 63U))) != 0;
    }

    void union_with(const ref VarBitset other) {
        w[0] |= other.w[0];
        w[1] |= other.w[1];
        w[2] |= other.w[2];
        w[3] |= other.w[3];
    }

    bool empty() const {
        return (w[0] | w[1] | w[2] | w[3]) == 0;
    }

    uint extract_sorted(uint* out_vars, uint max_out) const {
        uint cnt = 0;
        for (uint word = 0; word < 4; word++) {
            ulong bits = w[word];
            while (bits != 0 && cnt < max_out) {
                uint b = 0;
                ulong t = bits;
                while ((t & 1UL) == 0) {
                    t >>= 1;
                    b++;
                }
                out_vars[cnt++] = (word << 6) + b;
                bits &= (bits - 1UL);
            }
        }
        return cnt;
    }
}

__gshared VarBitset[MAX_EXPRS] g_fv_cache;

void compute_free_vars(int expr_id, ref VarBitset out_fv) {
    out_fv.clear();
    if (expr_id < 0 || cast(uint)expr_id >= g_pool.num_exprs) return;

    const ref Expr e = g_pool.exprs[expr_id];
    VarBitset tmp;

    final switch (e.kind) {
        case ExprKind.Lit:
            break;
        case ExprKind.Var:
            out_fv.set(e.var_id);
            break;
        case ExprKind.Prim:
            compute_free_vars(e.a, out_fv);
            compute_free_vars(e.b, tmp);
            out_fv.union_with(tmp);
            break;
        case ExprKind.If:
            compute_free_vars(e.a, out_fv);
            compute_free_vars(e.b, tmp);
            out_fv.union_with(tmp);
            compute_free_vars(e.c, tmp);
            out_fv.union_with(tmp);
            break;
        case ExprKind.Tuple:
            for (ubyte i = 0; i < e.arity; i++) {
                compute_free_vars(g_pool.arg_pool[e.list_off + i], tmp);
                out_fv.union_with(tmp);
            }
            break;
        case ExprKind.Proj:
            compute_free_vars(e.a, out_fv);
            break;
        case ExprKind.Let:
            compute_free_vars(e.b, out_fv);
            out_fv.unset(e.var_id);
            compute_free_vars(e.a, tmp);
            out_fv.union_with(tmp);
            break;
        case ExprKind.Lam:
            compute_free_vars(e.a, out_fv);
            for (ubyte i = 0; i < e.arity; i++) {
                out_fv.unset(g_pool.id_pool[e.list_off + i]);
            }
            break;
        case ExprKind.App:
            compute_free_vars(e.a, out_fv);
            for (ubyte i = 0; i < e.arity; i++) {
                compute_free_vars(g_pool.arg_pool[e.list_off + i], tmp);
                out_fv.union_with(tmp);
            }
            break;
        case ExprKind.LetRec:
            compute_free_vars(e.a, out_fv);
            if (e.arity == 2) {
                compute_free_vars(e.b, tmp);
                out_fv.union_with(tmp);
            }
            compute_free_vars(e.c, tmp);
            out_fv.union_with(tmp);
            out_fv.unset(e.var_id);
            if (e.arity == 2) {
                out_fv.unset(e.var_id2);
            }
            break;
    }

    g_fv_cache[expr_id] = out_fv;
}
