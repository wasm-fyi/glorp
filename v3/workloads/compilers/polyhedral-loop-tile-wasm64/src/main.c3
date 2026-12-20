module main;
import mem;
import polyhedron;
import fm_project;
import dependence;
import codegen;

codegen::SimBuffers g_sim;
polyhedron::Polyhedron g_orig;
polyhedron::Polyhedron g_trans;
polyhedron::Polyhedron g_tiled;
fm_project::LoopNestBounds g_b_orig;
fm_project::LoopNestBounds g_b_opt;

fn void init_buffers(long n, long m, ulong seed) {
    mem::mem_zero((char*)&g_sim, (usz)(codegen::BUF_CELLS * 6 * 8));
    for (int i = 0; i < (int)n && i < codegen::BUF_STRIDE; i++) {
        for (int j = 0; j < (int)m && j < codegen::BUF_STRIDE; j++) {
            int idx = i * codegen::BUF_STRIDE + j;
            long v = (long)(((ulong)(i * 31 + j * 17) ^ seed) & 0xFF) - 64;
            g_sim.mat_a[idx] = v;
            g_sim.mat_b[idx] = (long)(((ulong)(i * 13 + j * 29 + 7) ^ seed) & 0x7F) - 32;
            g_sim.grid_orig[idx] = v;
            g_sim.grid_opt[idx] = v;
        }
    }
}

fn ulong hash_bounds(ulong h, fm_project::LoopNestBounds* b) {
    h = mem::mix64(h, (ulong)b.num_loops);
    for (int l = 0; l < b.num_loops; l++) {
        h = mem::mix64(h, (ulong)b.levels[l].lb_count);
        h = mem::mix64(h, (ulong)b.levels[l].ub_count);
        for (int r = 0; r < b.levels[l].lb_count; r++) {
            for (int c = 0; c <= polyhedron::MAX_VARS; c++) {
                h = mem::mix64(h, (ulong)b.levels[l].lbs[r].c[c]);
            }
        }
        for (int r = 0; r < b.levels[l].ub_count; r++) {
            for (int c = 0; c <= polyhedron::MAX_VARS; c++) {
                h = mem::mix64(h, (ulong)b.levels[l].ubs[r].c[c]);
            }
        }
    }
    return h;
}

fn polyhedron::AffineRow make_row(long p0, long p1, long x0, long x1, long x2, long k) {
    polyhedron::AffineRow r;
    for (int i = 0; i <= polyhedron::MAX_VARS; i++) r.c[i] = 0;
    r.c[0] = p0;
    r.c[1] = p1;
    r.c[2] = x0;
    r.c[3] = x1;
    r.c[4] = x2;
    r.c[polyhedron::MAX_VARS] = k;
    return r;
}

fn ulong benchmark() @export("benchmark") {
    ulong digest = 0xcbf29ce484222325;

    // -----------------------------------------------------------------
    // Test 1: 2D Wavefront Stencil with deps (1, 0) and (1, -1).
    // Direct tiling is ILLEGAL (negative j-dep -1), skewing by U = [1 0; 1 1]
    // maps deps to (1, 0) and (1, 0) -> tiling becomes LEGAL!
    // -----------------------------------------------------------------
    {
        polyhedron::poly_init(&g_orig, 2, 2); // params: N (col 0), M (col 1); loops: i (col 2), j (col 3)
        polyhedron::AffineRow r0 = make_row(0, 0,  1, 0, 0,  0);  polyhedron::poly_add_row(&g_orig, &r0); // i >= 0
        polyhedron::AffineRow r1 = make_row(1, 0, -1, 0, 0, -1);  polyhedron::poly_add_row(&g_orig, &r1); // N - 1 - i >= 0
        polyhedron::AffineRow r2 = make_row(0, 0,  0, 1, 0,  0);  polyhedron::poly_add_row(&g_orig, &r2); // j >= 0
        polyhedron::AffineRow r3 = make_row(0, 1,  0,-1, 0, -1);  polyhedron::poly_add_row(&g_orig, &r3); // M - 1 - j >= 0

        dependence::DepSystem ds;
        dependence::dep_init(&ds);
        long[6] d1 = {1, 0, 0, 0, 0, 0};
        long[6] d2 = {1,-1, 0, 0, 0, 0};
        dependence::dep_add(&ds, 2, &d1[0]);
        dependence::dep_add(&ds, 2, &d2[0]);

        polyhedron::UnimodularMat ident;
        ident.dim = 2;
        ident.m[0][0] = 1; ident.m[0][1] = 0;
        ident.m[1][0] = 0; ident.m[1][1] = 1;
        if (!polyhedron::invert_unimodular(&ident)) return 0xDEAD0001;

        bool lex_ok = false;
        bool tile_ok = false;
        if (dependence::check_tiling_legality(&ds, &ident, &lex_ok, &tile_ok)) return 0xDEAD0002;
        if (!lex_ok || tile_ok) return 0xDEAD0003;

        polyhedron::UnimodularMat skew;
        skew.dim = 2;
        skew.m[0][0] = 1; skew.m[0][1] = 0;
        skew.m[1][0] = 1; skew.m[1][1] = 1;
        if (!polyhedron::invert_unimodular(&skew)) return 0xDEAD0004;
        if (!dependence::check_tiling_legality(&ds, &skew, &lex_ok, &tile_ok)) return 0xDEAD0005;

        polyhedron::apply_unimodular(&g_orig, &skew, &g_trans);

        int[2] tiles1 = {4, 4};
        polyhedron::apply_tiling(&g_trans, &tiles1[0], &g_tiled);

        fm_project::extract_loop_bounds(&g_orig, &g_b_orig);
        fm_project::extract_loop_bounds(&g_tiled, &g_b_opt);
        if (g_b_orig.empty || g_b_opt.empty) return 0xDEAD0006;

        digest = hash_bounds(digest, &g_b_opt);

        for (int trial = 0; trial < 3; trial++) {
            long n = (long)(12 + trial * 3);
            long m = (long)(14 + trial * 2);
            init_buffers(n, m, 0xA11CE + (ulong)trial);

            long[polyhedron::MAX_VARS] vals_o;
            long[polyhedron::MAX_VARS] vals_p;
            vals_o[0] = n; vals_o[1] = m;
            vals_p[0] = n; vals_p[1] = m;
            ulong iters_o = 0;
            ulong iters_p = 0;

            codegen::run_poly_rec(&g_b_orig, 0, &vals_o[0], 0, &g_sim.grid_orig[0], &g_sim.mat_a[0], &g_sim.mat_b[0], null, 2, &iters_o);
            codegen::run_poly_rec(&g_b_opt,  0, &vals_p[0], 0, &g_sim.grid_opt[0],  &g_sim.mat_a[0], &g_sim.mat_b[0], &skew, 2, &iters_p);

            if (iters_o != iters_p || iters_o != (ulong)(n * m)) return 0xDEAD0007;
            for (int idx = 0; idx < codegen::BUF_CELLS; idx++) {
                if (g_sim.grid_orig[idx] != g_sim.grid_opt[idx]) return 0xDEAD0008;
                digest = mem::mix64(digest, (ulong)g_sim.grid_opt[idx]);
            }
        }
    }

    // -----------------------------------------------------------------
    // Test 2: Triangular 2D loop (0 <= i < N, i <= j < N) -> Interchange + Tiling (3, 5)
    // -----------------------------------------------------------------
    {
        polyhedron::poly_init(&g_orig, 2, 2);
        polyhedron::AffineRow r0 = make_row(0, 0,  1, 0, 0,  0); polyhedron::poly_add_row(&g_orig, &r0);
        polyhedron::AffineRow r1 = make_row(1, 0, -1, 0, 0, -1); polyhedron::poly_add_row(&g_orig, &r1);
        polyhedron::AffineRow r2 = make_row(0, 0, -1, 1, 0,  0); polyhedron::poly_add_row(&g_orig, &r2);
        polyhedron::AffineRow r3 = make_row(1, 0,  0,-1, 0, -1); polyhedron::poly_add_row(&g_orig, &r3);

        polyhedron::UnimodularMat swap;
        swap.dim = 2;
        swap.m[0][0] = 0; swap.m[0][1] = 1;
        swap.m[1][0] = 1; swap.m[1][1] = 0;
        if (!polyhedron::invert_unimodular(&swap)) return 0xDEAD0010;

        polyhedron::apply_unimodular(&g_orig, &swap, &g_trans);

        int[2] tiles2 = {3, 5};
        polyhedron::apply_tiling(&g_trans, &tiles2[0], &g_tiled);

        fm_project::extract_loop_bounds(&g_orig, &g_b_orig);
        fm_project::extract_loop_bounds(&g_tiled, &g_b_opt);
        if (g_b_orig.empty || g_b_opt.empty) return 0xDEAD0011;
        digest = hash_bounds(digest, &g_b_opt);

        for (int trial = 0; trial < 3; trial++) {
            long n = (long)(13 + trial * 4);
            init_buffers(n, n, 0xB0B000 + (ulong)trial);
            long[polyhedron::MAX_VARS] vals_o;
            long[polyhedron::MAX_VARS] vals_p;
            vals_o[0] = n; vals_o[1] = n;
            vals_p[0] = n; vals_p[1] = n;
            ulong iters_o = 0;
            ulong iters_p = 0;

            codegen::run_poly_rec(&g_b_orig, 0, &vals_o[0], 1, &g_sim.grid_orig[0], &g_sim.mat_a[0], &g_sim.mat_b[0], null, 2, &iters_o);
            codegen::run_poly_rec(&g_b_opt,  0, &vals_p[0], 1, &g_sim.grid_opt[0],  &g_sim.mat_a[0], &g_sim.mat_b[0], &swap, 2, &iters_p);

            ulong expected_tri = (ulong)(n * (n + 1) / 2);
            if (iters_o != expected_tri || iters_p != expected_tri) return 0xDEAD0012;
            for (int idx = 0; idx < codegen::BUF_CELLS; idx++) {
                if (g_sim.grid_orig[idx] != g_sim.grid_opt[idx]) return 0xDEAD0013;
                digest = mem::mix64(digest, (ulong)g_sim.grid_opt[idx]);
            }
        }
    }

    // -----------------------------------------------------------------
    // Test 3: 3D GEMM (i, j, k) -> Interchange (i, k, j) + Skew + 3D Tiling (4, 3, 4)
    // -----------------------------------------------------------------
    {
        polyhedron::poly_init(&g_orig, 2, 3);
        polyhedron::AffineRow r0 = make_row(0, 0,  1, 0, 0,  0); polyhedron::poly_add_row(&g_orig, &r0);
        polyhedron::AffineRow r1 = make_row(1, 0, -1, 0, 0, -1); polyhedron::poly_add_row(&g_orig, &r1);
        polyhedron::AffineRow r2 = make_row(0, 0,  0, 1, 0,  0); polyhedron::poly_add_row(&g_orig, &r2);
        polyhedron::AffineRow r3 = make_row(1, 0,  0,-1, 0, -1); polyhedron::poly_add_row(&g_orig, &r3);
        polyhedron::AffineRow r4 = make_row(0, 0,  0, 0, 1,  0); polyhedron::poly_add_row(&g_orig, &r4);
        polyhedron::AffineRow r5 = make_row(0, 1,  0, 0,-1, -1); polyhedron::poly_add_row(&g_orig, &r5);

        polyhedron::UnimodularMat u3;
        u3.dim = 3;
        u3.m[0][0] = 1; u3.m[0][1] = 0; u3.m[0][2] = 0;
        u3.m[1][0] = 0; u3.m[1][1] = 0; u3.m[1][2] = 1;
        u3.m[2][0] = 0; u3.m[2][1] = 1; u3.m[2][2] = 1;
        if (!polyhedron::invert_unimodular(&u3)) return 0xDEAD0020;

        polyhedron::apply_unimodular(&g_orig, &u3, &g_trans);

        int[3] tiles3 = {4, 3, 4};
        polyhedron::apply_tiling(&g_trans, &tiles3[0], &g_tiled);

        fm_project::extract_loop_bounds(&g_orig, &g_b_orig);
        fm_project::extract_loop_bounds(&g_tiled, &g_b_opt);
        if (g_b_orig.empty || g_b_opt.empty) return 0xDEAD0021;
        digest = hash_bounds(digest, &g_b_opt);

        long n = 10;
        long m = 9;
        init_buffers(n, n, 0xCAFEBABE);
        long[polyhedron::MAX_VARS] vals_o;
        long[polyhedron::MAX_VARS] vals_p;
        vals_o[0] = n; vals_o[1] = m;
        vals_p[0] = n; vals_p[1] = m;
        ulong iters_o = 0;
        ulong iters_p = 0;

        codegen::run_poly_rec(&g_b_orig, 0, &vals_o[0], 2, &g_sim.mat_c_orig[0], &g_sim.mat_a[0], &g_sim.mat_b[0], null, 3, &iters_o);
        codegen::run_poly_rec(&g_b_opt,  0, &vals_p[0], 2, &g_sim.mat_c_opt[0],  &g_sim.mat_a[0], &g_sim.mat_b[0], &u3, 3, &iters_p);

        if (iters_o != (ulong)(n * n * m) || iters_p != iters_o) return 0xDEAD0022;
        for (int idx = 0; idx < codegen::BUF_CELLS; idx++) {
            if (g_sim.mat_c_orig[idx] != g_sim.mat_c_opt[idx]) return 0xDEAD0023;
            digest = mem::mix64(digest, (ulong)g_sim.mat_c_opt[idx]);
        }
    }

    return digest;
}
