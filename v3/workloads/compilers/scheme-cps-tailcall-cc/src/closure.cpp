#include "closure.hpp"

namespace scm {

static bool sym_in(const Vec<SymId> &v, SymId s) {
    for (uint32_t i = 0; i < v.len; i++) {
        if (v[i] == s) return true;
    }
    return false;
}

static void sym_add_unique(Vec<SymId> &v, SymId s) {
    if (!sym_in(v, s)) v.push(s);
}

static void collect_fvs_expr(const CpsExpr *e, const Vec<SymId> &bound, Vec<SymId> &out);

static void collect_fvs_atom(const CpsAtom &a, const Vec<SymId> &bound, Vec<SymId> &out) {
    if (a.kind == CpsAtomKind::Var) {
        if (!sym_in(bound, a.sym)) sym_add_unique(out, a.sym);
        return;
    }
    if (a.kind == CpsAtomKind::Lam) {
        Vec<SymId> b2 = bound.clone();
        for (uint32_t i = 0; i < a.params.len; i++) b2.push(a.params[i]);
        collect_fvs_expr(a.body, b2, out);
    }
}

static void collect_fvs_expr(const CpsExpr *e, const Vec<SymId> &bound, Vec<SymId> &out) {
    if (!e) return;
    switch (e->kind) {
        case CpsExprKind::Halt:
            collect_fvs_atom(e->atom, bound, out);
            break;
        case CpsExprKind::LetPrim: {
            for (uint32_t i = 0; i < e->args.len; i++) {
                collect_fvs_atom(e->args[i], bound, out);
            }
            Vec<SymId> b2 = bound.clone();
            b2.push(e->dst);
            collect_fvs_expr(e->next, b2, out);
            break;
        }
        case CpsExprKind::If:
            collect_fvs_atom(e->atom, bound, out);
            collect_fvs_expr(e->next, bound, out);
            collect_fvs_expr(e->else_br, bound, out);
            break;
        case CpsExprKind::App:
            collect_fvs_atom(e->atom, bound, out);
            for (uint32_t i = 0; i < e->args.len; i++) {
                collect_fvs_atom(e->args[i], bound, out);
            }
            break;
    }
}

struct LocalScope {
    uint32_t cur_fn_id = 0xffffffffu;
    uint32_t next_local = 0;
    Vec<SymId> local_syms;
    Vec<uint32_t> local_slots;
    Vec<SymId> env_syms;

    uint32_t bind_local(SymId s) {
        uint32_t slot = next_local++;
        local_syms.push(s);
        local_slots.push(slot);
        return slot;
    }

    FlatVal lookup(SymId s) const {
        for (int32_t i = static_cast<int32_t>(local_syms.len) - 1; i >= 0; i--) {
            if (local_syms[static_cast<uint32_t>(i)] == s) {
                FlatVal v{};
                v.kind = FlatValKind::Local;
                v.slot = local_slots[static_cast<uint32_t>(i)];
                return v;
            }
        }
        for (uint32_t i = 0; i < env_syms.len; i++) {
            if (env_syms[i] == s) {
                FlatVal v{};
                v.kind = FlatValKind::EnvSlot;
                v.fn_id = cur_fn_id;
                v.slot = i;
                return v;
            }
        }
        __builtin_trap();
    }
};

struct FlatConverter {
    FlatModule mod;

    void record_arity(uint32_t ar) {
        for (uint32_t i = 0; i < mod.used_arities.len; i++) {
            if (mod.used_arities[i] == ar) return;
        }
        mod.used_arities.push(ar);
    }

    uint32_t hoist_lambda(const CpsAtom &lam, Vec<SymId> &out_caps) {
        Vec<SymId> bound = lam.params.clone();
        collect_fvs_expr(lam.body, bound, out_caps);

        uint32_t fid = mod.fns.len;
        record_arity(lam.params.len);

        FlatFn fn{};
        fn.fn_id = fid;
        fn.arity = lam.params.len;
        fn.num_captures = out_caps.len;
        mod.fns.push(fn);

        // Local 0 is the closure env struct `(ref $clos_base)`; params occupy 1..=arity
        LocalScope inner;
        inner.cur_fn_id = fid;
        inner.next_local = 1;
        for (uint32_t i = 0; i < lam.params.len; i++) {
            inner.bind_local(lam.params[i]);
        }
        inner.env_syms = out_caps.clone();

        FlatExpr *fbody = lower_expr(lam.body, inner);
        mod.fns[fid].body = fbody;
        mod.fns[fid].num_locals = inner.next_local;
        return fid;
    }

    FlatVal lower_atom(const CpsAtom &a, const LocalScope &scope) {
        FlatVal v{};
        switch (a.kind) {
            case CpsAtomKind::Int:
                v.kind = FlatValKind::Int;
                v.ival = a.ival;
                return v;
            case CpsAtomKind::Bool:
                v.kind = FlatValKind::Bool;
                v.ival = a.ival;
                return v;
            case CpsAtomKind::Nil:
                v.kind = FlatValKind::Nil;
                return v;
            case CpsAtomKind::Var:
                return scope.lookup(a.sym);
            case CpsAtomKind::Lam: {
                Vec<SymId> cap_syms;
                uint32_t fid = hoist_lambda(a, cap_syms);
                v.kind = FlatValKind::MakeClosure;
                v.fn_id = fid;
                for (uint32_t i = 0; i < cap_syms.len; i++) {
                    v.caps.push(scope.lookup(cap_syms[i]));
                }
                mod.closure_allocs++;
                return v;
            }
        }
        return v;
    }

    FlatExpr *lower_expr(const CpsExpr *e, LocalScope &scope) {
        FlatExpr *fe = alloc_obj<FlatExpr>();
        switch (e->kind) {
            case CpsExprKind::Halt:
                fe->kind = FlatExprKind::Halt;
                fe->val = lower_atom(e->atom, scope);
                return fe;
            case CpsExprKind::LetPrim: {
                fe->kind = FlatExprKind::LetPrim;
                fe->prim = e->prim;
                for (uint32_t i = 0; i < e->args.len; i++) {
                    fe->args.push(lower_atom(e->args[i], scope));
                }
                uint32_t saved_syms = scope.local_syms.len;
                fe->dst_local = scope.bind_local(e->dst);
                fe->next = lower_expr(e->next, scope);
                scope.local_syms.len = saved_syms;
                scope.local_slots.len = saved_syms;
                return fe;
            }
            case CpsExprKind::If:
                fe->kind = FlatExprKind::If;
                fe->val = lower_atom(e->atom, scope);
                fe->next = lower_expr(e->next, scope);
                fe->else_br = lower_expr(e->else_br, scope);
                return fe;
            case CpsExprKind::App: {
                record_arity(e->args.len);
                if (e->atom.kind == CpsAtomKind::Lam) {
                    // Known target -> direct Wasm 3.0 `return_call $fid`!
                    Vec<SymId> cap_syms;
                    uint32_t fid = hoist_lambda(e->atom, cap_syms);
                    fe->kind = FlatExprKind::DirectTailCall;
                    fe->target_fn_id = fid;
                    for (uint32_t i = 0; i < cap_syms.len; i++) {
                        fe->caps.push(scope.lookup(cap_syms[i]));
                    }
                    for (uint32_t i = 0; i < e->args.len; i++) {
                        fe->args.push(lower_atom(e->args[i], scope));
                    }
                    mod.direct_tail_calls++;
                    mod.closure_allocs++;
                    return fe;
                }
                // Runtime closure -> indirect Wasm 3.0 `return_call_ref`!
                fe->kind = FlatExprKind::IndirectTailCall;
                fe->val = lower_atom(e->atom, scope);
                for (uint32_t i = 0; i < e->args.len; i++) {
                    fe->args.push(lower_atom(e->args[i], scope));
                }
                mod.indirect_tail_calls++;
                return fe;
            }
        }
        return fe;
    }
};

FlatModule closure_convert_cps(CpsExpr *root) {
    FlatConverter conv;
    LocalScope main_scope;
    main_scope.cur_fn_id = 0xffffffffu;
    main_scope.next_local = 0;
    conv.mod.main_body = conv.lower_expr(root, main_scope);
    conv.mod.main_num_locals = main_scope.next_local;
    return conv.mod;
}

} // namespace scm
