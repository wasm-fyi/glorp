module main;

import ir;
import freevars;
import convert;
import vm;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

// Program 1: Curried nested closure composition + deep variable capture
// let base = 10 in
// let mk = \a -> \b -> \c -> (base + a * b) - c in
// let compose = \f -> \g -> \x -> f(g(x)) in
// let f1 = mk(3)(4) in
// let f2 = mk(5)(6) in
// compose(f1)(f2)(7)
private int build_nested_closures(long base_val) {
    enum uint V_BASE = 1, V_MK = 2, V_A = 3, V_B = 4, V_C = 5;
    enum uint V_COMP = 6, V_F = 7, V_G = 8, V_X = 9, V_F1 = 10, V_F2 = 11;

    uint[1] p_c = [V_C];
    uint[1] p_b = [V_B];
    uint[1] p_a = [V_A];
    int inner_c = mk_lam(&p_c[0], 1,
        mk_prim(PrimOp.Sub,
            mk_prim(PrimOp.Add, mk_var(V_BASE), mk_prim(PrimOp.Mul, mk_var(V_A), mk_var(V_B))),
            mk_var(V_C)));
    int lam_mk = mk_lam(&p_a[0], 1, mk_lam(&p_b[0], 1, inner_c));

    uint[1] p_x = [V_X];
    uint[1] p_g = [V_G];
    uint[1] p_f = [V_F];
    int[1] ax = [mk_var(V_X)];
    int gx = mk_app(mk_var(V_G), &ax[0], 1);
    int[1] agx = [gx];
    int fgx = mk_app(mk_var(V_F), &agx[0], 1);
    int lam_comp = mk_lam(&p_f[0], 1, mk_lam(&p_g[0], 1, mk_lam(&p_x[0], 1, fgx)));

    int[1] a3 = [mk_lit(3)];
    int[1] a4 = [mk_lit(4)];
    int[1] a5 = [mk_lit(5)];
    int[1] a6 = [mk_lit(6)];
    int call_f1 = mk_app(mk_app(mk_var(V_MK), &a3[0], 1), &a4[0], 1);
    int call_f2 = mk_app(mk_app(mk_var(V_MK), &a5[0], 1), &a6[0], 1);

    int[1] af1 = [mk_var(V_F1)];
    int[1] af2 = [mk_var(V_F2)];
    int[1] a7  = [mk_lit(7)];
    int res_call = mk_app(mk_app(mk_app(mk_var(V_COMP), &af1[0], 1), &af2[0], 1), &a7[0], 1);

    int body = mk_let(V_MK, lam_mk,
        mk_let(V_COMP, lam_comp,
            mk_let(V_F1, call_f1,
                mk_let(V_F2, call_f2, res_call))));
    return mk_let(V_BASE, mk_lit(base_val), body);
}

// Program 2: Recursive fib + mutual recursion even/odd via LetRec + captured outer multiplier
private int build_rec_and_mutual(long mult_val, long n_val) {
    enum uint V_MULT = 20, V_FIB = 21, V_N = 22, V_EVEN = 23, V_ODD = 24, V_K = 25;

    // fib(n) = if n < 2 then n else fib(n-1) + fib(n-2)
    uint[1] p_n = [V_N];
    int n_lt_2 = mk_prim(PrimOp.Lt, mk_var(V_N), mk_lit(2));
    int[1] nm1 = [mk_prim(PrimOp.Sub, mk_var(V_N), mk_lit(1))];
    int[1] nm2 = [mk_prim(PrimOp.Sub, mk_var(V_N), mk_lit(2))];
    int fib_body = mk_if(n_lt_2,
        mk_var(V_N),
        mk_prim(PrimOp.Add, mk_app(mk_var(V_FIB), &nm1[0], 1), mk_app(mk_var(V_FIB), &nm2[0], 1)));
    int lam_fib = mk_lam(&p_n[0], 1, fib_body);

    // mutual recursion: even(k), odd(k) capturing V_MULT on base case!
    uint[1] p_k = [V_K];
    int[1] km1 = [mk_prim(PrimOp.Sub, mk_var(V_K), mk_lit(1))];
    int lam_even = mk_lam(&p_k[0], 1,
        mk_if(mk_prim(PrimOp.Eq, mk_var(V_K), mk_lit(0)),
            mk_var(V_MULT),
            mk_app(mk_var(V_ODD), &km1[0], 1)));
    int[1] km1_2 = [mk_prim(PrimOp.Sub, mk_var(V_K), mk_lit(1))];
    int lam_odd = mk_lam(&p_k[0], 1,
        mk_if(mk_prim(PrimOp.Eq, mk_var(V_K), mk_lit(0)),
            mk_lit(0),
            mk_app(mk_var(V_EVEN), &km1_2[0], 1)));

    int[1] arg_fib = [mk_lit(n_val)];
    int[1] arg_ev = [mk_lit(n_val + 4)];
    int[1] arg_od = [mk_lit(n_val + 3)];
    int[3] tup_items = [
        mk_app(mk_var(V_FIB), &arg_fib[0], 1),
        mk_app(mk_var(V_EVEN), &arg_ev[0], 1),
        mk_app(mk_var(V_ODD), &arg_od[0], 1)
    ];
    int tup = mk_tuple(&tup_items[0], 3);
    int sum_expr = mk_prim(PrimOp.Add, mk_proj(tup, 0),
        mk_prim(PrimOp.Add, mk_proj(tup, 1), mk_proj(tup, 2)));

    int inner_rec = mk_letrec2(V_EVEN, lam_even, V_ODD, lam_odd, sum_expr);
    int outer_rec = mk_letrec1(V_FIB, lam_fib, inner_rec);
    return mk_let(V_MULT, mk_lit(mult_val), outer_rec);
}

// Program 3: Higher-order Church-encoded arithmetic & tuple-state reducer
private int build_church_and_fold(long x0, long y0) {
    enum uint V_ZERO = 40, V_SUCC = 41, V_ADD = 42, V_MUL = 43, V_TOINT = 44;
    enum uint V_F = 45, V_X = 46, V_N = 47, V_M = 48, V_I = 49, V_C2 = 50, V_C3 = 51, V_C5 = 52;

    uint[2] p_fx = [V_F, V_X];
    int c_zero = mk_lam(&p_fx[0], 2, mk_var(V_X));

    // succ(n) = \f x -> f(n(f, x))
    uint[1] p_n = [V_N];
    int[2] fx_args = [mk_var(V_F), mk_var(V_X)];
    int[1] nfx_arg = [mk_app(mk_var(V_N), &fx_args[0], 2)];
    int c_succ = mk_lam(&p_n[0], 1,
        mk_lam(&p_fx[0], 2, mk_app(mk_var(V_F), &nfx_arg[0], 1)));

    // add(m, n) = \f x -> m(f, n(f, x))
    uint[2] p_mn = [V_M, V_N];
    int[2] add_inner_args = [mk_var(V_F), mk_app(mk_var(V_N), &fx_args[0], 2)];
    int c_add = mk_lam(&p_mn[0], 2,
        mk_lam(&p_fx[0], 2, mk_app(mk_var(V_M), &add_inner_args[0], 2)));

    // mul(m, n) = \f x -> m(\y -> n(f, y), x)
    enum uint V_Y = 53;
    uint[1] p_y = [V_Y];
    int[2] fy_args = [mk_var(V_F), mk_var(V_Y)];
    int inner_lam = mk_lam(&p_y[0], 1, mk_app(mk_var(V_N), &fy_args[0], 2));
    int[2] mul_args = [inner_lam, mk_var(V_X)];
    int c_mul = mk_lam(&p_mn[0], 2,
        mk_lam(&p_fx[0], 2, mk_app(mk_var(V_M), &mul_args[0], 2)));

    // to_int(n) = n(\i -> i + y0, x0) (captures x0 and y0!)
    int[1] p_i = [V_I];
    uint[1] pu_i = [V_I];
    int step_lam = mk_lam(&pu_i[0], 1, mk_prim(PrimOp.Add, mk_var(V_I), mk_lit(y0)));
    int[2] ti_args = [step_lam, mk_lit(x0)];
    int c_toint = mk_lam(&p_n[0], 1, mk_app(mk_var(V_N), &ti_args[0], 2));

    int[1] az = [mk_var(V_ZERO)];
    int s1 = mk_app(mk_var(V_SUCC), &az[0], 1);
    int[1] as1 = [s1];
    int s2 = mk_app(mk_var(V_SUCC), &as1[0], 1);
    int[1] a2 = [mk_var(V_C2)];
    int s3 = mk_app(mk_var(V_SUCC), &a2[0], 1);
    int[2] add23 = [mk_var(V_C2), mk_var(V_C3)];
    int s5 = mk_app(mk_var(V_ADD), &add23[0], 2);
    int[2] mul35 = [mk_var(V_C3), mk_var(V_C5)];
    int c15 = mk_app(mk_var(V_MUL), &mul35[0], 2);
    int[1] a15 = [c15];
    int final_call = mk_app(mk_var(V_TOINT), &a15[0], 1);

    return mk_let(V_ZERO, c_zero,
        mk_let(V_SUCC, c_succ,
            mk_let(V_ADD, c_add,
                mk_let(V_MUL, c_mul,
                    mk_let(V_TOINT, c_toint,
                        mk_let(V_C2, s2,
                            mk_let(V_C3, s3,
                                mk_let(V_C5, s5, final_call))))))));
}

ulong benchmark() {
    ulong checksum = 0xcbf29ce484222325UL;

    for (long round = 0; round < 16; round++) {
        ir_reset();
        vm_reset();

        int p1 = build_nested_closures(10 + round * 7);
        int c1 = closure_convert_program(p1);
        if (c1 < 0) return 0xDEAD0001UL;
        Val r1_src = eval_source(p1, -1);
        Val r1_cvt = eval_converted(c1, null, null, -1);
        if (r1_src.kind != ValKind.Int || r1_cvt.kind != ValKind.Int || r1_src.i != r1_cvt.i) {
            return 0xDEAD0002UL;
        }
        checksum = fnv1a64_u64(checksum, cast(ulong)r1_cvt.i);

        ir_reset();
        vm_reset();
        int p2 = build_rec_and_mutual(100 + round * 13, 6 + (round % 5));
        int c2 = closure_convert_program(p2);
        if (c2 < 0) return 0xDEAD0003UL;
        Val r2_src = eval_source(p2, -1);
        Val r2_cvt = eval_converted(c2, null, null, -1);
        if (r2_src.kind != ValKind.Int || r2_cvt.kind != ValKind.Int || r2_src.i != r2_cvt.i) {
            return 0xDEAD0004UL;
        }
        checksum = fnv1a64_u64(checksum, cast(ulong)r2_cvt.i);

        ir_reset();
        vm_reset();
        int p3 = build_church_and_fold(round * 3 + 1, (round % 7) + 2);
        int c3 = closure_convert_program(p3);
        if (c3 < 0) return 0xDEAD0005UL;
        Val r3_src = eval_source(p3, -1);
        Val r3_cvt = eval_converted(c3, null, null, -1);
        if (r3_src.kind != ValKind.Int || r3_cvt.kind != ValKind.Int || r3_src.i != r3_cvt.i) {
            return 0xDEAD0006UL;
        }
        checksum = fnv1a64_u64(checksum, cast(ulong)r3_cvt.i);

        // Verify all lifted functions are closed and hash their arity + capture counts
        for (uint fi = 0; fi < g_pool.num_funcs; fi++) {
            if (!g_pool.funcs[fi].is_closed) return 0xDEAD0007UL;
            ulong meta_word = (cast(ulong)g_pool.funcs[fi].arity << 8) | g_pool.funcs[fi].num_captures;
            checksum = fnv1a64_u64(checksum, meta_word);
        }
    }

    return checksum;
}
