module main;
import ssa;
import osr;

SsaGraph g_ssa;
OsrContext g_osr;

fn ulong mix64(ulong h, ulong v) {
    ulong x = h ^ v;
    x *= 0x100000001b3;
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccd;
    x ^= x >> 33;
    return x;
}

fn int count_loop_muls(SsaGraph* g) {
    int c = 0;
    for (int i = 0; i < g.num_nodes; i++) {
        if (g.nodes[i].block >= ssa::BLOCK_HEADER && g.nodes[i].op == SsaOp.MUL) {
            c++;
        }
    }
    return c;
}

// Program 1: Classic affine address & stride arithmetic:
// i = 0; i_next = i + step; out0 = i * stride + base; out1 = (i + 3) * scale - offset
fn void build_affine_stride_ssa(SsaGraph* g, int trips) {
    ssa::graph_init(g, trips);
    int c0 = ssa::add_const(g, 0);
    int c3 = ssa::add_const(g, 3);
    int p_stride = ssa::add_param(g, 0);
    int p_base   = ssa::add_param(g, 1);
    int p_step   = ssa::add_param(g, 2);
    int p_scale  = ssa::add_param(g, 3);
    int p_off    = ssa::add_const(g, 17);

    int iv_phi = ssa::add_phi(g, ssa::BLOCK_HEADER, c0, -1);
    int iv_next = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, iv_phi, p_step, 0);
    g.nodes[iv_phi].rhs = iv_next;

    int m1 = ssa::add_node(g, SsaOp.MUL, ssa::BLOCK_BODY, iv_phi, p_stride, 0);
    int a1 = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, m1, p_base, 0);

    int i3 = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, iv_phi, c3, 0);
    int m2 = ssa::add_node(g, SsaOp.MUL, ssa::BLOCK_BODY, i3, p_scale, 0);
    int s2 = ssa::add_node(g, SsaOp.SUB, ssa::BLOCK_BODY, m2, p_off, 0);

    // Common subexpression sharing i * stride + base + 11
    int c11 = ssa::add_const(g, 11);
    int m3 = ssa::add_node(g, SsaOp.MUL, ssa::BLOCK_BODY, iv_phi, p_stride, 0);
    int a3 = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, m3, p_base, 0);
    int a4 = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, a3, c11, 0);

    ssa::add_output(g, a1);
    ssa::add_output(g, s2);
    ssa::add_output(g, a4);
}

// Program 2: Dual-IV countdown & coupled stride polynomial:
// i = init_i, i -= 2; j = init_j, j += 5; out0 = i * s1 + j * s2; out1 = (i * s1) * 3
fn void build_dual_iv_ssa(SsaGraph* g, int trips) {
    ssa::graph_init(g, trips);
    int p_init_i = ssa::add_param(g, 0);
    int p_init_j = ssa::add_param(g, 1);
    int p_s1     = ssa::add_param(g, 2);
    int p_s2     = ssa::add_param(g, 3);
    int c2       = ssa::add_const(g, 2);
    int c5       = ssa::add_const(g, 5);
    int c3       = ssa::add_const(g, 3);

    int i_phi = ssa::add_phi(g, ssa::BLOCK_HEADER, p_init_i, -1);
    int i_next = ssa::add_node(g, SsaOp.SUB, ssa::BLOCK_BODY, i_phi, c2, 0);
    g.nodes[i_phi].rhs = i_next;

    int j_phi = ssa::add_phi(g, ssa::BLOCK_HEADER, p_init_j, -1);
    int j_next = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, j_phi, c5, 0);
    g.nodes[j_phi].rhs = j_next;

    int m_i = ssa::add_node(g, SsaOp.MUL, ssa::BLOCK_BODY, i_phi, p_s1, 0);
    int m_j = ssa::add_node(g, SsaOp.MUL, ssa::BLOCK_BODY, j_phi, p_s2, 0);
    int sum = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, m_i, m_j, 0);
    int scaled = ssa::add_node(g, SsaOp.MUL, ssa::BLOCK_BODY, m_i, c3, 0);

    ssa::add_output(g, sum);
    ssa::add_output(g, scaled);
}

// Program 3: Chained linear expressions with invariant preheader arithmetic
fn void build_chained_ssa(SsaGraph* g, int trips, int seed) {
    ssa::graph_init(g, trips);
    int p0 = ssa::add_param(g, 0);
    int p1 = ssa::add_param(g, 1);
    int p2 = ssa::add_param(g, 2);
    int p3 = ssa::add_param(g, 3);

    // Preheader invariant expression: inv = (p0 + p1) * 3 - p2
    int c3 = ssa::add_const(g, 3);
    int pre1 = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_PREHEADER, p0, p1, 0);
    int pre2 = ssa::add_node(g, SsaOp.MUL, ssa::BLOCK_PREHEADER, pre1, c3, 0);
    int inv  = ssa::add_node(g, SsaOp.SUB, ssa::BLOCK_PREHEADER, pre2, p2, 0);

    int iv = ssa::add_phi(g, ssa::BLOCK_HEADER, p0, -1);
    int step = ssa::add_const(g, 1 + (seed & 7));
    int iv_next = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, iv, step, 0);
    g.nodes[iv].rhs = iv_next;

    int cur = iv;
    for (int k = 0; k < 4; k++) {
        int mult = ssa::add_const(g, 2 + ((seed + k) & 3));
        int off = ((k & 1) == 0) ? inv : p3;
        int m = ssa::add_node(g, SsaOp.MUL, ssa::BLOCK_BODY, cur, mult, 0);
        int a = ssa::add_node(g, SsaOp.ADD, ssa::BLOCK_BODY, m, off, 0);
        ssa::add_output(g, a);
        cur = a;
    }
}

fn ulong benchmark() @export("benchmark") {
    ulong digest = 0xcbf29ce484222325;

    for (int trial = 0; trial < 12; trial++) {
        int[4] params = {
            7 + trial * 3,
            100 + trial * 17,
            1 + (trial & 3),
            5 + (trial % 7)
        };
        int trips = 32 + (trial % 4) * 16;

        int kind = trial % 3;
        if (kind == 0) {
            build_affine_stride_ssa(&g_ssa, trips);
        } else if (kind == 1) {
            build_dual_iv_ssa(&g_ssa, trips);
        } else {
            build_chained_ssa(&g_ssa, trips, trial);
        }

        int muls_before = count_loop_muls(&g_ssa);
        if (muls_before == 0) return 0xDEAD0001;

        ulong orig_hash = ssa::eval_graph(&g_ssa, &params[0], 4);

        osr::osr_init(&g_osr, &g_ssa);
        osr::run_osr(&g_osr);

        int muls_after = count_loop_muls(&g_ssa);
        if (muls_after != 0) return 0xDEAD0002;
        if (g_osr.reductions == 0) return 0xDEAD0003;

        ulong opt_hash = ssa::eval_graph(&g_ssa, &params[0], 4);
        if (opt_hash != orig_hash) return 0xDEAD0004;

        digest = mix64(digest, orig_hash);
        digest = mix64(digest, (ulong)g_osr.reductions | ((ulong)g_osr.iv_sccs << 16) | ((ulong)muls_before << 32));
    }

    return digest;
}
