module convert;

import ir;
import freevars;

extern(C) @nogc nothrow:

enum BindingKind : ubyte {
    None = 0,
    Param = 1,
    EnvSlot = 2,
    Local = 3,
}

struct ScopeEnv {
    BindingKind[MAX_VARS] kind;
    ubyte[MAX_VARS] slot;
}

private int alloc_cexpr(CExpr c) {
    int idx = cast(int)g_pool.num_cexprs++;
    g_pool.cexprs[idx] = c;
    return idx;
}

private uint push_carg_list(const(int)* items, ubyte n) {
    uint off = g_pool.num_cargs;
    for (ubyte i = 0; i < n; i++) {
        g_pool.carg_pool[g_pool.num_cargs++] = items[i];
    }
    return off;
}

private int emit_var_lookup(uint var_id, const ref ScopeEnv scope_) {
    CExpr ce;
    ce.op = PrimOp.Add;
    ce.imm = 0;
    ce.a = -1; ce.b = -1; ce.c = -1;
    ce.list_off = 0; ce.list_off2 = 0; ce.arity2 = 0; ce.fn_id2 = 0;
    ce.id2 = 0;

    final switch (scope_.kind[var_id]) {
        case BindingKind.Param:
            ce.kind = CExprKind.Param;
            ce.arity = scope_.slot[var_id];
            ce.id = var_id;
            return alloc_cexpr(ce);
        case BindingKind.EnvSlot:
            ce.kind = CExprKind.EnvLoad;
            ce.arity = scope_.slot[var_id];
            ce.id = var_id;
            return alloc_cexpr(ce);
        case BindingKind.Local:
        case BindingKind.None:
            ce.kind = CExprKind.Local;
            ce.arity = 0;
            ce.id = var_id;
            return alloc_cexpr(ce);
    }
}

private uint lift_lambda(int lam_expr_id, const(uint)* captures, ubyte n_caps) {
    const ref Expr lam = g_pool.exprs[lam_expr_id];
    ScopeEnv fn_scope;
    for (uint i = 0; i < MAX_VARS; i++) {
        fn_scope.kind[i] = BindingKind.None;
        fn_scope.slot[i] = 0;
    }

    for (ubyte i = 0; i < n_caps; i++) {
        uint v = captures[i];
        fn_scope.kind[v] = BindingKind.EnvSlot;
        fn_scope.slot[v] = i;
    }
    for (ubyte i = 0; i < lam.arity; i++) {
        uint p = g_pool.id_pool[lam.list_off + i];
        fn_scope.kind[p] = BindingKind.Param;
        fn_scope.slot[p] = i;
    }

    uint fn_id = g_pool.num_funcs++;
    g_pool.funcs[fn_id] = LiftedFunc(fn_id, lam.arity, n_caps, -1, false);
    int cbody = convert_with_scope(lam.a, fn_scope);
    g_pool.funcs[fn_id].body = cbody;
    g_pool.funcs[fn_id].is_closed = verify_cexpr_closed(cbody);
    return fn_id;
}

private int convert_with_scope(int expr_id, ref ScopeEnv scope_) {
    const ref Expr e = g_pool.exprs[expr_id];
    CExpr ce;
    ce.op = e.op;
    ce.arity = e.arity;
    ce.id = e.var_id;
    ce.id2 = e.var_id2;
    ce.imm = e.imm;
    ce.a = -1; ce.b = -1; ce.c = -1;
    ce.list_off = 0; ce.list_off2 = 0; ce.arity2 = 0; ce.fn_id2 = 0;

    final switch (e.kind) {
        case ExprKind.Lit:
            ce.kind = CExprKind.Lit;
            return alloc_cexpr(ce);
        case ExprKind.Var:
            return emit_var_lookup(e.var_id, scope_);
        case ExprKind.Prim:
            ce.kind = CExprKind.Prim;
            ce.a = convert_with_scope(e.a, scope_);
            ce.b = convert_with_scope(e.b, scope_);
            return alloc_cexpr(ce);
        case ExprKind.If:
            ce.kind = CExprKind.If;
            ce.a = convert_with_scope(e.a, scope_);
            ce.b = convert_with_scope(e.b, scope_);
            ce.c = convert_with_scope(e.c, scope_);
            return alloc_cexpr(ce);
        case ExprKind.Tuple: {
            int[MAX_CAPTURES] items;
            for (ubyte i = 0; i < e.arity; i++) {
                items[i] = convert_with_scope(g_pool.arg_pool[e.list_off + i], scope_);
            }
            ce.kind = CExprKind.Tuple;
            ce.list_off = push_carg_list(&items[0], e.arity);
            return alloc_cexpr(ce);
        }
        case ExprKind.Proj:
            ce.kind = CExprKind.Proj;
            ce.a = convert_with_scope(e.a, scope_);
            return alloc_cexpr(ce);
        case ExprKind.Let: {
            int cval = convert_with_scope(e.a, scope_);
            BindingKind prev_k = scope_.kind[e.var_id];
            ubyte prev_s = scope_.slot[e.var_id];
            scope_.kind[e.var_id] = BindingKind.Local;
            scope_.slot[e.var_id] = 0;
            int cbody = convert_with_scope(e.b, scope_);
            scope_.kind[e.var_id] = prev_k;
            scope_.slot[e.var_id] = prev_s;

            ce.kind = CExprKind.Let;
            ce.a = cval;
            ce.b = cbody;
            return alloc_cexpr(ce);
        }
        case ExprKind.Lam: {
            uint[MAX_CAPTURES] caps;
            uint n_caps = g_fv_cache[expr_id].extract_sorted(&caps[0], MAX_CAPTURES);
            uint fn_id = lift_lambda(expr_id, &caps[0], cast(ubyte)n_caps);

            int[MAX_CAPTURES] cap_exprs;
            for (uint i = 0; i < n_caps; i++) {
                cap_exprs[i] = emit_var_lookup(caps[i], scope_);
            }
            ce.kind = CExprKind.MakeClosure;
            ce.id = fn_id;
            ce.arity = cast(ubyte)n_caps;
            ce.list_off = push_carg_list(&cap_exprs[0], cast(ubyte)n_caps);
            return alloc_cexpr(ce);
        }
        case ExprKind.App: {
            int cfn = convert_with_scope(e.a, scope_);
            int[MAX_PARAMS] cargs;
            for (ubyte i = 0; i < e.arity; i++) {
                cargs[i] = convert_with_scope(g_pool.arg_pool[e.list_off + i], scope_);
            }
            ce.kind = CExprKind.CallClosure;
            ce.a = cfn;
            ce.list_off = push_carg_list(&cargs[0], e.arity);
            return alloc_cexpr(ce);
        }
        case ExprKind.LetRec: {
            BindingKind prev_k0 = scope_.kind[e.var_id];
            ubyte prev_s0 = scope_.slot[e.var_id];
            scope_.kind[e.var_id] = BindingKind.Local;

            BindingKind prev_k1 = BindingKind.None;
            ubyte prev_s1 = 0;
            if (e.arity == 2) {
                prev_k1 = scope_.kind[e.var_id2];
                prev_s1 = scope_.slot[e.var_id2];
                scope_.kind[e.var_id2] = BindingKind.Local;
            }

            uint[MAX_CAPTURES] caps0;
            uint n_caps0 = g_fv_cache[e.a].extract_sorted(&caps0[0], MAX_CAPTURES);
            uint fn_id0 = lift_lambda(e.a, &caps0[0], cast(ubyte)n_caps0);

            int[MAX_CAPTURES] cap_exprs0;
            for (uint i = 0; i < n_caps0; i++) {
                cap_exprs0[i] = emit_var_lookup(caps0[i], scope_);
            }

            uint fn_id1 = 0;
            uint n_caps1 = 0;
            uint list_off1 = 0;
            if (e.arity == 2) {
                uint[MAX_CAPTURES] caps1;
                n_caps1 = g_fv_cache[e.b].extract_sorted(&caps1[0], MAX_CAPTURES);
                fn_id1 = lift_lambda(e.b, &caps1[0], cast(ubyte)n_caps1);

                int[MAX_CAPTURES] cap_exprs1;
                for (uint i = 0; i < n_caps1; i++) {
                    cap_exprs1[i] = emit_var_lookup(caps1[i], scope_);
                }
                list_off1 = push_carg_list(&cap_exprs1[0], cast(ubyte)n_caps1);
            }

            int cbody = convert_with_scope(e.c, scope_);

            scope_.kind[e.var_id] = prev_k0;
            scope_.slot[e.var_id] = prev_s0;
            if (e.arity == 2) {
                scope_.kind[e.var_id2] = prev_k1;
                scope_.slot[e.var_id2] = prev_s1;
            }

            ce.kind = CExprKind.LetRecClos;
            ce.id = e.var_id;
            ce.id2 = e.var_id2;
            ce.a = cast(int)fn_id0; // store fn_id0 in .a
            ce.fn_id2 = fn_id1;
            ce.arity = cast(ubyte)n_caps0;
            ce.arity2 = cast(ubyte)n_caps1;
            ce.list_off = push_carg_list(&cap_exprs0[0], cast(ubyte)n_caps0);
            ce.list_off2 = list_off1;
            ce.c = cbody;
            ce.b = e.arity; // 1 or 2 bindings
            return alloc_cexpr(ce);
        }
    }
}

bool verify_cexpr_closed(int cexpr_id) {
    if (cexpr_id < 0 || cast(uint)cexpr_id >= g_pool.num_cexprs) return false;
    const ref CExpr ce = g_pool.cexprs[cexpr_id];
    final switch (ce.kind) {
        case CExprKind.Lit:
        case CExprKind.Param:
        case CExprKind.EnvLoad:
        case CExprKind.Local:
            return true;
        case CExprKind.Prim:
            return verify_cexpr_closed(ce.a) && verify_cexpr_closed(ce.b);
        case CExprKind.If:
            return verify_cexpr_closed(ce.a) && verify_cexpr_closed(ce.b) && verify_cexpr_closed(ce.c);
        case CExprKind.Tuple:
        case CExprKind.MakeClosure:
            for (ubyte i = 0; i < ce.arity; i++) {
                if (!verify_cexpr_closed(g_pool.carg_pool[ce.list_off + i])) return false;
            }
            return true;
        case CExprKind.Proj:
            return verify_cexpr_closed(ce.a);
        case CExprKind.Let:
            return verify_cexpr_closed(ce.a) && verify_cexpr_closed(ce.b);
        case CExprKind.CallClosure:
            if (!verify_cexpr_closed(ce.a)) return false;
            for (ubyte i = 0; i < ce.arity; i++) {
                if (!verify_cexpr_closed(g_pool.carg_pool[ce.list_off + i])) return false;
            }
            return true;
        case CExprKind.LetRecClos:
            for (ubyte i = 0; i < ce.arity; i++) {
                if (!verify_cexpr_closed(g_pool.carg_pool[ce.list_off + i])) return false;
            }
            for (ubyte i = 0; i < ce.arity2; i++) {
                if (!verify_cexpr_closed(g_pool.carg_pool[ce.list_off2 + i])) return false;
            }
            return verify_cexpr_closed(ce.c);
    }
}

int closure_convert_program(int root_expr) {
    VarBitset top_fv;
    compute_free_vars(root_expr, top_fv);
    if (!top_fv.empty()) return -1;

    ScopeEnv empty_scope;
    for (uint i = 0; i < MAX_VARS; i++) {
        empty_scope.kind[i] = BindingKind.None;
        empty_scope.slot[i] = 0;
    }
    return convert_with_scope(root_expr, empty_scope);
}
