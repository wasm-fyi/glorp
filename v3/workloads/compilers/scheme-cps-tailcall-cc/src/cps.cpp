#include "cps.hpp"

namespace scm {

static CpsAtom atom_int(int32_t v) {
    CpsAtom a{};
    a.kind = CpsAtomKind::Int;
    a.ival = v;
    return a;
}

static CpsAtom atom_bool(bool b) {
    CpsAtom a{};
    a.kind = CpsAtomKind::Bool;
    a.ival = b ? 1 : 0;
    return a;
}

static CpsAtom atom_nil() {
    CpsAtom a{};
    a.kind = CpsAtomKind::Nil;
    return a;
}

static CpsAtom atom_var(SymId s) {
    CpsAtom a{};
    a.kind = CpsAtomKind::Var;
    a.sym = s;
    return a;
}

static CpsAtom atom_lam(Vec<SymId> params, CpsExpr *body) {
    CpsAtom a{};
    a.kind = CpsAtomKind::Lam;
    a.params = params;
    a.body = body;
    return a;
}

static CpsExpr *cps_halt(CpsAtom v) {
    CpsExpr *e = alloc_obj<CpsExpr>();
    e->kind = CpsExprKind::Halt;
    e->atom = v;
    return e;
}

static CpsExpr *cps_letprim(SymId dst, PrimOp op, Vec<CpsAtom> args, CpsExpr *next) {
    CpsExpr *e = alloc_obj<CpsExpr>();
    e->kind = CpsExprKind::LetPrim;
    e->dst = dst;
    e->prim = op;
    e->args = args;
    e->next = next;
    return e;
}

static CpsExpr *cps_if(CpsAtom cond, CpsExpr *t, CpsExpr *f) {
    CpsExpr *e = alloc_obj<CpsExpr>();
    e->kind = CpsExprKind::If;
    e->atom = cond;
    e->next = t;
    e->else_br = f;
    return e;
}

static CpsExpr *cps_app(CpsAtom fn, Vec<CpsAtom> args) {
    CpsExpr *e = alloc_obj<CpsExpr>();
    e->kind = CpsExprKind::App;
    e->atom = fn;
    e->args = args;
    return e;
}

static CpsExpr *cps_app1(CpsAtom k, CpsAtom v) {
    Vec<CpsAtom> args;
    args.push(v);
    return cps_app(k, args);
}

// Track boxed (letrec) variable mappings -> box cell symbol
struct BoxEnv {
    Vec<SymId> vars;
    Vec<SymId> cells;

    SymId lookup_cell(SymId v) const {
        for (int32_t i = static_cast<int32_t>(vars.len) - 1; i >= 0; i--) {
            if (vars[static_cast<uint32_t>(i)] == v) {
                return cells[static_cast<uint32_t>(i)];
            }
        }
        return INVALID_SYM;
    }

    BoxEnv clone() const {
        BoxEnv out;
        out.vars = vars.clone();
        out.cells = cells.clone();
        return out;
    }

    BoxEnv shadow(const Vec<SymId> &params) const {
        BoxEnv out = clone();
        for (uint32_t i = 0; i < params.len; i++) {
            out.vars.push(params[i]);
            out.cells.push(INVALID_SYM); // shadowed by non-boxed param
        }
        return out;
    }
};

struct CpsConverter {
    SymTable &syms;

    explicit CpsConverter(SymTable &st) : syms(st) {}

    // Convert expression `e`, invoking meta-continuation `k_atom` with the resulting atom.
    // `k_atom` is a CPS continuation (either a Var referring to a continuation param,
    // or a Lam `(lambda (r) ...)`).
    CpsExpr *convert(CoreExpr *e, const BoxEnv &benv, CpsAtom k_atom) {
        switch (e->kind) {
            case CoreKind::Int:
                return apply_cont(k_atom, atom_int(e->ival));
            case CoreKind::Bool:
                return apply_cont(k_atom, atom_bool(e->ival != 0));
            case CoreKind::Nil:
                return apply_cont(k_atom, atom_nil());
            case CoreKind::Var: {
                SymId cell = benv.lookup_cell(e->sym);
                if (cell != INVALID_SYM) {
                    SymId tmp = syms.gensym("u");
                    Vec<CpsAtom> a;
                    a.push(atom_var(cell));
                    return cps_letprim(tmp, PrimOp::Unbox, a, apply_cont(k_atom, atom_var(tmp)));
                }
                return apply_cont(k_atom, atom_var(e->sym));
            }
            case CoreKind::Lambda: {
                SymId kparam = syms.gensym("k");
                Vec<SymId> cps_params = e->params.clone();
                cps_params.push(kparam);
                BoxEnv inner = benv.shadow(e->params);
                CpsExpr *cbody = convert(e->a, inner, atom_var(kparam));
                return apply_cont(k_atom, atom_lam(cps_params, cbody));
            }
            case CoreKind::If: {
                // Reify continuation `k` once if it's a lambda so we don't duplicate code
                if (k_atom.kind == CpsAtomKind::Lam) {
                    SymId ksym = syms.gensym("jk");
                    Vec<SymId> ps;
                    ps.push(ksym);
                    CpsExpr *body = convert(e, benv, atom_var(ksym));
                    Vec<CpsAtom> args;
                    args.push(k_atom);
                    return cps_app(atom_lam(ps, body), args);
                }
                SymId cvar = syms.gensym("c");
                CpsExpr *then_cps = convert(e->b, benv, k_atom);
                CpsExpr *else_cps = convert(e->c, benv, k_atom);
                Vec<SymId> kp;
                kp.push(cvar);
                CpsAtom ck = atom_lam(kp, cps_if(atom_var(cvar), then_cps, else_cps));
                return convert(e->a, benv, ck);
            }
            case CoreKind::Begin: {
                return convert_seq(e->args, 0, benv, k_atom);
            }
            case CoreKind::Prim: {
                Vec<CpsAtom> evaled;
                return convert_prim_args(e->prim, e->args, 0, evaled, benv, k_atom);
            }
            case CoreKind::App: {
                SymId fvar = syms.gensym("fn");
                Vec<CpsAtom> evaled;
                CpsExpr *after_fn =
                    convert_app_args(atom_var(fvar), e->args, 0, evaled, benv, k_atom);
                Vec<SymId> fp;
                fp.push(fvar);
                return convert(e->a, benv, atom_lam(fp, after_fn));
            }
            case CoreKind::CallCC: {
                // (call/cc f) with current continuation k:
                // First reify k if it's a lambda, then evaluate f -> fv,
                // construct escape continuation esc = (lambda (v _dyn_k) (k v)),
                // and tail-call (fv esc k)!
                if (k_atom.kind == CpsAtomKind::Lam) {
                    SymId ksym = syms.gensym("ck");
                    Vec<SymId> ps;
                    ps.push(ksym);
                    CpsExpr *body = convert(e, benv, atom_var(ksym));
                    Vec<CpsAtom> args;
                    args.push(k_atom);
                    return cps_app(atom_lam(ps, body), args);
                }
                SymId fvar = syms.gensym("ccf");
                SymId vparam = syms.gensym("ccv");
                SymId ignk = syms.gensym("ignk");
                Vec<SymId> esc_params;
                esc_params.push(vparam);
                esc_params.push(ignk);
                CpsAtom esc_lam = atom_lam(esc_params, cps_app1(k_atom, atom_var(vparam)));

                Vec<CpsAtom> call_args;
                call_args.push(esc_lam);
                call_args.push(k_atom);
                CpsExpr *call_f = cps_app(atom_var(fvar), call_args);

                Vec<SymId> fp;
                fp.push(fvar);
                return convert(e->a, benv, atom_lam(fp, call_f));
            }
            case CoreKind::LetRec: {
                // Allocate mutable WasmGC box cells for every letrec binding,
                // evaluate each initializer in the boxed environment, set-box!, then run body.
                BoxEnv next_env = benv.clone();
                Vec<SymId> cells;
                for (uint32_t i = 0; i < e->params.len; i++) {
                    SymId c = syms.gensym("box");
                    cells.push(c);
                    next_env.vars.push(e->params[i]);
                    next_env.cells.push(c);
                }
                CpsExpr *inner = convert_letrec_inits(e->args, cells, 0, next_env, e->a, k_atom);
                for (int32_t i = static_cast<int32_t>(cells.len) - 1; i >= 0; i--) {
                    Vec<CpsAtom> a;
                    a.push(atom_nil());
                    inner = cps_letprim(cells[static_cast<uint32_t>(i)], PrimOp::MakeBox, a, inner);
                }
                return inner;
            }
        }
        return cps_halt(atom_int(0));
    }

    // Immediate administrative beta-reduction when applying a single-arg continuation lambda
    CpsExpr *apply_cont(CpsAtom k, CpsAtom val) {
        if (k.kind == CpsAtomKind::Lam && k.params.len == 1) {
            return subst_expr(k.body, k.params[0], val);
        }
        return cps_app1(k, val);
    }

    CpsExpr *convert_seq(const Vec<CoreExpr *> &seq, uint32_t idx, const BoxEnv &benv, CpsAtom k) {
        if (idx + 1 >= seq.len) {
            return convert(seq[idx], benv, k);
        }
        SymId ign = syms.gensym("seq");
        Vec<SymId> ps;
        ps.push(ign);
        CpsExpr *rest = convert_seq(seq, idx + 1, benv, k);
        return convert(seq[idx], benv, atom_lam(ps, rest));
    }

    CpsExpr *convert_prim_args(PrimOp op, const Vec<CoreExpr *> &args, uint32_t idx,
                               Vec<CpsAtom> &acc, const BoxEnv &benv, CpsAtom k) {
        if (idx >= args.len) {
            SymId res = syms.gensym("t");
            return cps_letprim(res, op, acc.clone(), apply_cont(k, atom_var(res)));
        }
        SymId avar = syms.gensym("a");
        Vec<CpsAtom> next_acc = acc.clone();
        next_acc.push(atom_var(avar));
        CpsExpr *rest = convert_prim_args(op, args, idx + 1, next_acc, benv, k);
        Vec<SymId> ps;
        ps.push(avar);
        return convert(args[idx], benv, atom_lam(ps, rest));
    }

    CpsExpr *convert_app_args(CpsAtom fn, const Vec<CoreExpr *> &args, uint32_t idx,
                              Vec<CpsAtom> &acc, const BoxEnv &benv, CpsAtom k) {
        if (idx >= args.len) {
            Vec<CpsAtom> call_args = acc.clone();
            call_args.push(k);
            return cps_app(fn, call_args);
        }
        SymId avar = syms.gensym("arg");
        Vec<CpsAtom> next_acc = acc.clone();
        next_acc.push(atom_var(avar));
        CpsExpr *rest = convert_app_args(fn, args, idx + 1, next_acc, benv, k);
        Vec<SymId> ps;
        ps.push(avar);
        return convert(args[idx], benv, atom_lam(ps, rest));
    }

    CpsExpr *convert_letrec_inits(const Vec<CoreExpr *> &inits, const Vec<SymId> &cells,
                                  uint32_t idx, const BoxEnv &benv, CoreExpr *body, CpsAtom k) {
        if (idx >= inits.len) {
            return convert(body, benv, k);
        }
        SymId v = syms.gensym("init");
        SymId ign = syms.gensym("sb");
        CpsExpr *rest = convert_letrec_inits(inits, cells, idx + 1, benv, body, k);
        Vec<CpsAtom> sb_args;
        sb_args.push(atom_var(cells[idx]));
        sb_args.push(atom_var(v));
        CpsExpr *do_set = cps_letprim(ign, PrimOp::SetBox, sb_args, rest);
        Vec<SymId> ps;
        ps.push(v);
        return convert(inits[idx], benv, atom_lam(ps, do_set));
    }

    static bool contains_sym(const Vec<SymId> &v, SymId s) {
        for (uint32_t i = 0; i < v.len; i++) {
            if (v[i] == s) return true;
        }
        return false;
    }

    static CpsAtom subst_atom(const CpsAtom &a, SymId target, const CpsAtom &rep) {
        if (a.kind == CpsAtomKind::Var && a.sym == target) return rep;
        if (a.kind == CpsAtomKind::Lam) {
            if (contains_sym(a.params, target)) return a;
            CpsAtom out = a;
            out.body = subst_expr(a.body, target, rep);
            return out;
        }
        return a;
    }

    static CpsExpr *subst_expr(CpsExpr *e, SymId target, const CpsAtom &rep) {
        if (!e) return nullptr;
        CpsExpr *ne = alloc_obj<CpsExpr>();
        *ne = *e;
        switch (e->kind) {
            case CpsExprKind::Halt:
                ne->atom = subst_atom(e->atom, target, rep);
                return ne;
            case CpsExprKind::LetPrim: {
                Vec<CpsAtom> nargs;
                for (uint32_t i = 0; i < e->args.len; i++) {
                    nargs.push(subst_atom(e->args[i], target, rep));
                }
                ne->args = nargs;
                if (e->dst != target) {
                    ne->next = subst_expr(e->next, target, rep);
                }
                return ne;
            }
            case CpsExprKind::If:
                ne->atom = subst_atom(e->atom, target, rep);
                ne->next = subst_expr(e->next, target, rep);
                ne->else_br = subst_expr(e->else_br, target, rep);
                return ne;
            case CpsExprKind::App: {
                ne->atom = subst_atom(e->atom, target, rep);
                Vec<CpsAtom> nargs;
                for (uint32_t i = 0; i < e->args.len; i++) {
                    nargs.push(subst_atom(e->args[i], target, rep));
                }
                ne->args = nargs;
                return ne;
            }
        }
        return ne;
    }
};

CpsExpr *cps_convert(CoreExpr *expr, SymTable &syms) {
    CpsConverter conv(syms);
    SymId h = syms.gensym("halt_v");
    Vec<SymId> ps;
    ps.push(h);
    CpsAtom halt_k = atom_lam(ps, cps_halt(atom_var(h)));
    BoxEnv empty;
    return conv.convert(expr, empty, halt_k);
}

// ============================================================================
// CPS Optimization Pass: constant folding, dead LetPrim elimination,
// beta-contraction of immediately applied lambdas, and branch pruning.
// ============================================================================

static bool is_pure_prim(PrimOp op) {
    return op != PrimOp::MakeBox && op != PrimOp::Unbox && op != PrimOp::SetBox;
}

static bool try_fold_prim(PrimOp op, const Vec<CpsAtom> &args, CpsAtom &out) {
    if (args.len == 1) {
        if (op == PrimOp::ZeroP && args[0].kind == CpsAtomKind::Int) {
            out = atom_bool(args[0].ival == 0);
            return true;
        }
        if (op == PrimOp::Not && args[0].kind == CpsAtomKind::Bool) {
            out = atom_bool(args[0].ival == 0);
            return true;
        }
        if (op == PrimOp::NullP && args[0].kind == CpsAtomKind::Nil) {
            out = atom_bool(true);
            return true;
        }
        return false;
    }
    if (args.len == 2 && args[0].kind == CpsAtomKind::Int && args[1].kind == CpsAtomKind::Int) {
        int32_t a = args[0].ival;
        int32_t b = args[1].ival;
        switch (op) {
            case PrimOp::Add: out = atom_int(a + b); return true;
            case PrimOp::Sub: out = atom_int(a - b); return true;
            case PrimOp::Mul: out = atom_int(a * b); return true;
            case PrimOp::Div: if (b != 0) { out = atom_int(a / b); return true; } return false;
            case PrimOp::Mod: if (b != 0) { out = atom_int(a % b); return true; } return false;
            case PrimOp::Eq: out = atom_bool(a == b); return true;
            case PrimOp::Lt: out = atom_bool(a < b); return true;
            case PrimOp::Le: out = atom_bool(a <= b); return true;
            case PrimOp::Gt: out = atom_bool(a > b); return true;
            case PrimOp::Ge: out = atom_bool(a >= b); return true;
            default: return false;
        }
    }
    return false;
}

static bool var_used_atom(const CpsAtom &a, SymId s);
static bool var_used_expr(const CpsExpr *e, SymId s) {
    if (!e) return false;
    switch (e->kind) {
        case CpsExprKind::Halt:
            return var_used_atom(e->atom, s);
        case CpsExprKind::LetPrim:
            for (uint32_t i = 0; i < e->args.len; i++) {
                if (var_used_atom(e->args[i], s)) return true;
            }
            if (e->dst == s) return false;
            return var_used_expr(e->next, s);
        case CpsExprKind::If:
            return var_used_atom(e->atom, s) || var_used_expr(e->next, s) ||
                   var_used_expr(e->else_br, s);
        case CpsExprKind::App:
            if (var_used_atom(e->atom, s)) return true;
            for (uint32_t i = 0; i < e->args.len; i++) {
                if (var_used_atom(e->args[i], s)) return true;
            }
            return false;
    }
    return false;
}

static bool var_used_atom(const CpsAtom &a, SymId s) {
    if (a.kind == CpsAtomKind::Var) return a.sym == s;
    if (a.kind == CpsAtomKind::Lam) {
        for (uint32_t i = 0; i < a.params.len; i++) {
            if (a.params[i] == s) return false;
        }
        return var_used_expr(a.body, s);
    }
    return false;
}

static bool is_simple_atom(const CpsAtom &a) {
    return a.kind == CpsAtomKind::Int || a.kind == CpsAtomKind::Bool ||
           a.kind == CpsAtomKind::Nil || a.kind == CpsAtomKind::Var;
}

static CpsAtom opt_atom(const CpsAtom &a, CpsStats &st);

static CpsExpr *opt_expr(CpsExpr *e, CpsStats &st) {
    if (!e) return nullptr;
    st.nodes++;
    switch (e->kind) {
        case CpsExprKind::Halt:
            e->atom = opt_atom(e->atom, st);
            return e;
        case CpsExprKind::LetPrim: {
            for (uint32_t i = 0; i < e->args.len; i++) {
                e->args[i] = opt_atom(e->args[i], st);
            }
            CpsAtom folded{};
            if (is_pure_prim(e->prim) && try_fold_prim(e->prim, e->args, folded)) {
                st.folded_prims++;
                CpsExpr *sub = CpsConverter::subst_expr(e->next, e->dst, folded);
                return opt_expr(sub, st);
            }
            e->next = opt_expr(e->next, st);
            if (is_pure_prim(e->prim) && !var_used_expr(e->next, e->dst)) {
                st.folded_prims++;
                return e->next;
            }
            return e;
        }
        case CpsExprKind::If: {
            e->atom = opt_atom(e->atom, st);
            if (e->atom.kind == CpsAtomKind::Bool) {
                st.folded_prims++;
                return opt_expr(e->atom.ival != 0 ? e->next : e->else_br, st);
            }
            e->next = opt_expr(e->next, st);
            e->else_br = opt_expr(e->else_br, st);
            return e;
        }
        case CpsExprKind::App: {
            e->atom = opt_atom(e->atom, st);
            for (uint32_t i = 0; i < e->args.len; i++) {
                e->args[i] = opt_atom(e->args[i], st);
            }
            // Beta-contract immediately applied lambda if all arguments are simple atoms
            if (e->atom.kind == CpsAtomKind::Lam && e->atom.params.len == e->args.len) {
                bool all_simple = true;
                for (uint32_t i = 0; i < e->args.len; i++) {
                    if (!is_simple_atom(e->args[i])) {
                        all_simple = false;
                        break;
                    }
                }
                if (all_simple) {
                    st.beta_reduced++;
                    CpsExpr *body = e->atom.body;
                    for (uint32_t i = 0; i < e->args.len; i++) {
                        body = CpsConverter::subst_expr(body, e->atom.params[i], e->args[i]);
                    }
                    return opt_expr(body, st);
                }
            }
            st.tail_apps++;
            return e;
        }
    }
    return e;
}

static CpsAtom opt_atom(const CpsAtom &a, CpsStats &st) {
    if (a.kind == CpsAtomKind::Lam) {
        st.lambdas++;
        CpsAtom out = a;
        out.body = opt_expr(a.body, st);
        return out;
    }
    return a;
}

CpsExpr *cps_optimize(CpsExpr *expr, CpsStats &stats) {
    return opt_expr(expr, stats);
}

} // namespace scm
