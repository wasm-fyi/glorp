#include "fsub_ast.hpp"
#include "glorp_shim.h"

namespace fsub {

void* Arena::alloc(size_t bytes, size_t align) {
    (void)align;
    return glorp_malloc(bytes);
}

const Ty* Arena::ty_top() {
    if (!top_cached_) {
        Ty* t = static_cast<Ty*>(alloc(sizeof(Ty)));
        *t = Ty{TY_TOP, 0, nullptr, nullptr, nullptr, 0};
        top_cached_ = t;
    }
    return top_cached_;
}

const Ty* Arena::ty_int() {
    if (!int_cached_) {
        Ty* t = static_cast<Ty*>(alloc(sizeof(Ty)));
        *t = Ty{TY_INT, 0, nullptr, nullptr, nullptr, 0};
        int_cached_ = t;
    }
    return int_cached_;
}

const Ty* Arena::ty_var(int32_t idx) {
    Ty* t = static_cast<Ty*>(alloc(sizeof(Ty)));
    *t = Ty{TY_VAR, idx, nullptr, nullptr, nullptr, 0};
    return t;
}

const Ty* Arena::ty_arr(const Ty* dom, const Ty* cod) {
    Ty* t = static_cast<Ty*>(alloc(sizeof(Ty)));
    *t = Ty{TY_ARR, 0, dom, cod, nullptr, 0};
    return t;
}

const Ty* Arena::ty_all(const Ty* bound, const Ty* body) {
    Ty* t = static_cast<Ty*>(alloc(sizeof(Ty)));
    *t = Ty{TY_ALL, 0, bound, body, nullptr, 0};
    return t;
}

const Ty* Arena::ty_rcd(const TyField* fields, uint32_t n) {
    TyField* copy = static_cast<TyField*>(alloc(sizeof(TyField) * n));
    for (uint32_t i = 0; i < n; i++) copy[i] = fields[i];
    Ty* t = static_cast<Ty*>(alloc(sizeof(Ty)));
    *t = Ty{TY_RCD, 0, nullptr, nullptr, copy, n};
    return t;
}

const Tm* Arena::tm_var(int32_t idx) {
    Tm* m = static_cast<Tm*>(alloc(sizeof(Tm)));
    *m = Tm{TM_VAR, idx, nullptr, nullptr, nullptr, nullptr, 0};
    return m;
}

const Tm* Arena::tm_lit(int32_t val) {
    Tm* m = static_cast<Tm*>(alloc(sizeof(Tm)));
    *m = Tm{TM_LIT, val, nullptr, nullptr, nullptr, nullptr, 0};
    return m;
}

const Tm* Arena::tm_abs(const Ty* ann, const Tm* body) {
    Tm* m = static_cast<Tm*>(alloc(sizeof(Tm)));
    *m = Tm{TM_ABS, 0, ann, body, nullptr, nullptr, 0};
    return m;
}

const Tm* Arena::tm_app(const Tm* fn, const Tm* arg) {
    Tm* m = static_cast<Tm*>(alloc(sizeof(Tm)));
    *m = Tm{TM_APP, 0, nullptr, fn, arg, nullptr, 0};
    return m;
}

const Tm* Arena::tm_tabs(const Ty* bound, const Tm* body) {
    Tm* m = static_cast<Tm*>(alloc(sizeof(Tm)));
    *m = Tm{TM_TABS, 0, bound, body, nullptr, nullptr, 0};
    return m;
}

const Tm* Arena::tm_tapp(const Tm* fn, const Ty* targ) {
    Tm* m = static_cast<Tm*>(alloc(sizeof(Tm)));
    *m = Tm{TM_TAPP, 0, targ, fn, nullptr, nullptr, 0};
    return m;
}

const Tm* Arena::tm_rcd(const TmField* fields, uint32_t n) {
    TmField* copy = static_cast<TmField*>(alloc(sizeof(TmField) * n));
    for (uint32_t i = 0; i < n; i++) copy[i] = fields[i];
    Tm* m = static_cast<Tm*>(alloc(sizeof(Tm)));
    *m = Tm{TM_RCD, 0, nullptr, nullptr, nullptr, copy, n};
    return m;
}

const Tm* Arena::tm_proj(const Tm* rcd, int32_t label) {
    Tm* m = static_cast<Tm*>(alloc(sizeof(Tm)));
    *m = Tm{TM_PROJ, label, nullptr, rcd, nullptr, nullptr, 0};
    return m;
}

uint32_t build_fsub_suite(Arena& a, ProgramCase* out, uint32_t max_cases) {
    uint32_t cnt = 0;
    const Ty* top = a.ty_top();
    const Ty* tint = a.ty_int();

    TyField rx_f[1] = {{1, tint}};
    const Ty* rcd_x = a.ty_rcd(rx_f, 1);

    TyField rxy_f[2] = {{1, tint}, {2, tint}};
    const Ty* rcd_xy = a.ty_rcd(rxy_f, 2);

    TyField rxyz_f[3] = {{1, tint}, {2, tint}, {3, rcd_x}};
    const Ty* rcd_xyz = a.ty_rcd(rxyz_f, 3);

    // Case 0: Bounded polymorphic projector /\R <: {1:Int}. \r:R. r.1 applied to {1:42, 2:99}
    if (cnt < max_cases) {
        const Tm* get_x = a.tm_tabs(rcd_x, a.tm_abs(a.ty_var(0), a.tm_proj(a.tm_var(0), 1)));
        TmField lit_xy[2] = {{1, a.tm_lit(42)}, {2, a.tm_lit(99)}};
        const Tm* term = a.tm_app(a.tm_tapp(get_x, rcd_xy), a.tm_rcd(lit_xy, 2));

        ProgramCase& pc = out[cnt++];
        pc.term = term;
        pc.expect_well_typed_kernel = true;
        pc.expect_well_typed_full = true;
        pc.n_sub = 4;
        pc.sub_lhs[0] = rcd_xyz; pc.sub_rhs[0] = rcd_xy; // width
        pc.sub_lhs[1] = rcd_xy;  pc.sub_rhs[1] = rcd_xyz; // false
        pc.sub_lhs[2] = a.ty_arr(top, rcd_xy); pc.sub_rhs[2] = a.ty_arr(rcd_x, rcd_x); // contravariant
        pc.sub_lhs[3] = a.ty_all(rcd_x, a.ty_arr(a.ty_var(0), a.ty_var(0)));
        pc.sub_rhs[3] = a.ty_all(rcd_xy, a.ty_arr(a.ty_var(0), a.ty_var(0))); // false in kernel, true in full!
    }

    // Case 1: Bounded Church pair + contravariant projection combinator
    // pair = /\A<:Top. /\B<:Top. \x:A. \y:B. /\C<:Top. \f:(A->B->C). f x y
    if (cnt < max_cases) {
        const Ty* f_ty = a.ty_arr(a.ty_var(2), a.ty_arr(a.ty_var(1), a.ty_var(0)));
        const Tm* pair_body = a.tm_tabs(top, a.tm_abs(f_ty, a.tm_app(a.tm_app(a.tm_var(0), a.tm_var(2)), a.tm_var(1))));
        const Tm* mk_pair = a.tm_tabs(top, a.tm_tabs(top, a.tm_abs(a.ty_var(1), a.tm_abs(a.ty_var(0), pair_body))));
        TmField f_xy[2] = {{1, a.tm_lit(7)}, {2, a.tm_lit(11)}};
        const Tm* p1 = a.tm_app(a.tm_app(a.tm_tapp(a.tm_tapp(mk_pair, rcd_xy), tint), a.tm_rcd(f_xy, 2)), a.tm_lit(5));
        const Tm* fst_cb = a.tm_abs(rcd_x, a.tm_abs(tint, a.tm_proj(a.tm_var(1), 1)));
        const Tm* term = a.tm_app(a.tm_tapp(p1, tint), fst_cb);

        ProgramCase& pc = out[cnt++];
        pc.term = term;
        pc.expect_well_typed_kernel = true;
        pc.expect_well_typed_full = true;
        pc.n_sub = 3;
        pc.sub_lhs[0] = a.ty_arr(rcd_x, rcd_xy); pc.sub_rhs[0] = a.ty_arr(rcd_xy, rcd_x);
        pc.sub_lhs[1] = a.ty_arr(rcd_xy, rcd_x); pc.sub_rhs[1] = a.ty_arr(rcd_x, rcd_xy); // false
        pc.sub_lhs[2] = a.ty_all(top, a.ty_arr(a.ty_var(0), top));
        pc.sub_rhs[2] = a.ty_all(rcd_x, a.ty_arr(a.ty_var(0), top)); // kernel false, full true
    }

    // Case 2: Kernel vs Full bound contravariance inside TmApp
    // fn : (forall X <: {1:Int, 2:Int}. X -> {1:Int}) -> Int
    // arg : forall X <: {1:Int}. X -> {1:Int, 2:Int}
    if (cnt < max_cases) {
        const Ty* req_ty = a.ty_all(rcd_xy, a.ty_arr(a.ty_var(0), rcd_x));
        const Tm* fn = a.tm_abs(req_ty, a.tm_lit(100));
        const Tm* arg = a.tm_tabs(rcd_x, a.tm_abs(a.ty_var(0), a.tm_var(0))); // type: forall X<:{1:Int}. X -> X
        // Since X <: {1:Int}, X -> X <: X -> {1:Int}; in Full F_<:, {1,2} <: {1} so arg <: req_ty!
        ProgramCase& pc = out[cnt++];
        pc.term = a.tm_app(fn, arg);
        pc.expect_well_typed_kernel = false;
        pc.expect_well_typed_full = true;
        pc.n_sub = 2;
        pc.sub_lhs[0] = a.ty_all(rcd_x, a.ty_arr(a.ty_var(0), a.ty_var(0)));
        pc.sub_rhs[0] = req_ty;
        pc.sub_lhs[1] = rcd_xyz;
        pc.sub_rhs[1] = top;
    }

    // Case 3: Ill-typed bound violation (Int </: {1:Int})
    if (cnt < max_cases) {
        const Tm* poly = a.tm_tabs(rcd_x, a.tm_abs(a.ty_var(0), a.tm_proj(a.tm_var(0), 1)));
        ProgramCase& pc = out[cnt++];
        pc.term = a.tm_tapp(poly, tint);
        pc.expect_well_typed_kernel = false;
        pc.expect_well_typed_full = false;
        pc.n_sub = 2;
        pc.sub_lhs[0] = tint; pc.sub_rhs[0] = rcd_x;
        pc.sub_lhs[1] = rcd_x; pc.sub_rhs[1] = top;
    }

    // Procedural System F_<: corpus (52 diverse nested polymorphic record/arrow/universal cases)
    uint64_t rng = 0x9e3779b97f4a7c15ULL;
    while (cnt < max_cases) {
        uint64_t r0 = glorp_splitmix64(&rng);
        uint32_t depth = 1 + static_cast<uint32_t>(r0 % 3);
        uint32_t n_extra = static_cast<uint32_t>((r0 >> 8) % 3);

        TyField sup_f[4];
        TyField mid_f[6];
        TyField deep_f[8];
        uint32_t n_sup = 1 + (static_cast<uint32_t>(r0 >> 16) % 2);
        for (uint32_t i = 0; i < n_sup; i++) {
            sup_f[i] = TyField{static_cast<int32_t>(i + 1), (i % 2 == 0) ? tint : rcd_x};
            mid_f[i] = TyField{static_cast<int32_t>(i + 1), (i % 2 == 0) ? tint : rcd_xy};
            deep_f[i] = TyField{static_cast<int32_t>(i + 1), (i % 2 == 0) ? tint : rcd_xyz};
        }
        uint32_t n_mid = n_sup + n_extra;
        for (uint32_t i = 0; i < n_extra; i++) {
            mid_f[n_sup + i] = TyField{static_cast<int32_t>(n_sup + i + 10), tint};
            deep_f[n_sup + i] = TyField{static_cast<int32_t>(n_sup + i + 10), tint};
        }
        uint32_t n_deep = n_mid + 1;
        deep_f[n_mid] = TyField{99, rcd_xy};

        const Ty* sup_rcd = a.ty_rcd(sup_f, n_sup);
        const Ty* sub_rcd = a.ty_rcd(mid_f, n_mid);
        const Ty* deep_rcd = a.ty_rcd(deep_f, n_deep);

        // Build nested universal abstraction /\X_0 <: sup_rcd. /\X_1 <: X_0 ... \x:X_{d-1}. proj_1 x
        const Tm* body = a.tm_proj(a.tm_var(0), 1);
        const Ty* cur_var = a.ty_var(0);
        body = a.tm_abs(cur_var, body);
        for (uint32_t d = 1; d < depth; d++) {
            body = a.tm_tabs(a.ty_var(0), body);
        }
        body = a.tm_tabs(sup_rcd, body);

        // Apply type arguments down the chain: sub_rcd <: sup_rcd, deep_rcd <: sub_rcd
        const Tm* app = body;
        const Ty* arg_rcd_ty = sub_rcd;
        for (uint32_t d = 0; d < depth; d++) {
            const Ty* targ = (d == 0) ? sub_rcd : deep_rcd;
            app = a.tm_tapp(app, targ);
            arg_rcd_ty = targ;
        }

        // Construct concrete record argument matching the final targ
        TmField tm_f[8];
        for (uint32_t i = 0; i < arg_rcd_ty->n_fields; i++) {
            if (arg_rcd_ty->fields[i].ty->tag == TY_INT) {
                tm_f[i] = TmField{arg_rcd_ty->fields[i].label, a.tm_lit(static_cast<int32_t>(cnt * 13 + i))};
            } else if (arg_rcd_ty->fields[i].ty == rcd_xyz) {
                TmField inner_x[1] = {{1, a.tm_lit(3)}};
                TmField inner_xyz[3] = {{1, a.tm_lit(1)}, {2, a.tm_lit(2)}, {3, a.tm_rcd(inner_x, 1)}};
                tm_f[i] = TmField{arg_rcd_ty->fields[i].label, a.tm_rcd(inner_xyz, 3)};
            } else {
                TmField inner[2] = {{1, a.tm_lit(1)}, {2, a.tm_lit(2)}};
                tm_f[i] = TmField{arg_rcd_ty->fields[i].label, a.tm_rcd(inner, arg_rcd_ty->fields[i].ty->n_fields)};
            }
        }
        const Tm* term = a.tm_app(app, a.tm_rcd(tm_f, arg_rcd_ty->n_fields));

        ProgramCase& pc = out[cnt++];
        pc.term = term;
        pc.expect_well_typed_kernel = true;
        pc.expect_well_typed_full = true;
        pc.n_sub = 4;
        pc.sub_lhs[0] = sub_rcd; pc.sub_rhs[0] = sup_rcd;
        pc.sub_lhs[1] = a.ty_arr(sup_rcd, sub_rcd); pc.sub_rhs[1] = a.ty_arr(sub_rcd, sup_rcd);
        pc.sub_lhs[2] = a.ty_all(sup_rcd, a.ty_arr(a.ty_var(0), sub_rcd));
        pc.sub_rhs[2] = a.ty_all(sub_rcd, a.ty_arr(a.ty_var(0), sup_rcd));
        pc.sub_lhs[3] = a.ty_all(sub_rcd, a.ty_var(0));
        pc.sub_rhs[3] = a.ty_all(sup_rcd, a.ty_var(0)); // contravariant fail even in full!
    }

    return cnt;
}

} // namespace fsub
