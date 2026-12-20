module main;

import ir;
import gvn_pre;
import corpus;

ir::Function g_fn_orig;
ir::Function g_fn_opt;
gvn_pre::PreState g_pre_state;

alias BuilderFn = fn void(ir::Function*);

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong verify_case(BuilderFn builder, int a0, int a1, gvn_pre::PreStats* out_stats) {
    builder(&g_fn_orig);
    g_fn_opt = g_fn_orig;

    bool ok0 = false;
    bool ok1 = false;
    int pre0 = ir::eval_ir(&g_fn_orig, a0, a1, &ok0);
    if (!ok0) return 0xDEAD0001;

    gvn_pre::PreStats st = gvn_pre::run_gvn_pre(&g_fn_opt, &g_pre_state);
    int post0 = ir::eval_ir(&g_fn_opt, a0, a1, &ok1);
    if (!ok1 || pre0 != post0) return 0xDEAD0002;

    // Also verify opposite branch condition (swap a0, a1)
    bool ok2 = false;
    bool ok3 = false;
    int pre1 = ir::eval_ir(&g_fn_orig, a1, a0, &ok2);
    int post1 = ir::eval_ir(&g_fn_opt, a1, a0, &ok3);
    if (!ok2 || !ok3 || pre1 != post1) return 0xDEAD0003;

    *out_stats = st;
    ulong h = 0xcbf29ce484222325;
    h = fnv1a64(h, (ulong)(uint)post0);
    h = fnv1a64(h, (ulong)(uint)post1);
    h = fnv1a64(h, (ulong)st.hoisted_exprs);
    h = fnv1a64(h, (ulong)st.phis_inserted);
    h = fnv1a64(h, (ulong)st.crit_edges_split);
    h = fnv1a64(h, (ulong)st.eliminated_exprs);
    h = fnv1a64(h, (ulong)st.num_vns);
    return h;
}

fn ulong verify_kat() {
    gvn_pre::PreStats st;

    // 1. Asymmetric diamond: must hoist & eliminate (x * y) + 7
    ulong r0 = verify_case(&corpus::build_asymmetric_diamond, 5, 11, &st);
    if ((r0 >> 16) == 0xDEAD) return r0;
    if (st.hoisted_exprs < 2 || st.eliminated_exprs < 2) return 0xDEAD0010;

    // 2. Critical-edge diamond: must split critical edge b0 -> b2!
    ulong r1 = verify_case(&corpus::build_critical_edge_diamond, 4, 9, &st);
    if ((r1 >> 16) == 0xDEAD) return r1;
    if (st.crit_edges_split == 0 || st.hoisted_exprs < 2 || st.eliminated_exprs < 2) return 0xDEAD0011;

    // 3. Phi-translation + saturating float-to-int
    ulong r2 = verify_case(&corpus::build_phi_translate_fptosi, 2, 7, &st);
    if ((r2 >> 16) == 0xDEAD) return r2;
    if (st.hoisted_exprs == 0 || st.eliminated_exprs == 0) return 0xDEAD0012;

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_kat();
    if (err != 0) return err;

    // Table of function pointers (exercises Wasm reference-types / call_indirect)
    BuilderFn[3] builders = {
        &corpus::build_asymmetric_diamond,
        &corpus::build_critical_edge_diamond,
        &corpus::build_phi_translate_fptosi,
    };

    ulong h = 14695981039346656037;
    gvn_pre::PreStats st;

    for (uint pass = 0; pass < 4; pass++) {
        for (uint k = 0; k < 3; k++) {
            int a0 = (int)(pass * 5 + k * 3 + 2);
            int a1 = (int)(pass * 3 + k * 7 + 9);
            ulong r = verify_case(builders[k], a0, a1, &st);
            if ((r >> 16) == 0xDEAD) return r;
            h = fnv1a64(h, r);
        }

        for (uint g = 0; g < 6; g++) {
            corpus::build_procedural_pre(&g_fn_orig, pass * 16 + g + 1);
            g_fn_opt = g_fn_orig;

            int a0 = (int)(7 + g * 3);
            int a1 = (int)(13 + pass * 5);
            bool ok0 = false;
            bool ok1 = false;
            int p0 = ir::eval_ir(&g_fn_orig, a0, a1, &ok0);
            st = gvn_pre::run_gvn_pre(&g_fn_opt, &g_pre_state);
            int p1 = ir::eval_ir(&g_fn_opt, a0, a1, &ok1);
            if (!ok0 || !ok1 || p0 != p1) return 0xDEAD0020 + (ulong)g;

            bool ok2 = false;
            bool ok3 = false;
            int q0 = ir::eval_ir(&g_fn_orig, a1, a0, &ok2);
            int q1 = ir::eval_ir(&g_fn_opt, a1, a0, &ok3);
            if (!ok2 || !ok3 || q0 != q1) return 0xDEAD0030 + (ulong)g;

            h = fnv1a64(h, (ulong)(uint)p1);
            h = fnv1a64(h, (ulong)(uint)q1);
            h = fnv1a64(h, (ulong)st.hoisted_exprs);
            h = fnv1a64(h, (ulong)st.crit_edges_split);
            h = fnv1a64(h, (ulong)st.eliminated_exprs);
        }
    }

    return h;
}
