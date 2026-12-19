#include "csp_vm.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace csp {

void CspBuilder::init(uint32_t vars, uint64_t init_dom, uint32_t max_arcs) {
    n_vars = vars;
    n_arcs = 0;
    cap_arcs = max_arcs;
    doms = (uint64_t *)glorp_malloc(sizeof(uint64_t) * vars);
    arcs = (Arc *)glorp_malloc(sizeof(Arc) * max_arcs);
    for (uint32_t i = 0; i < vars; i++) doms[i] = init_dom;
}

void CspBuilder::add_dir_arc(uint32_t a, uint32_t b, uint32_t op, uint32_t param) {
    if (n_arcs < cap_arcs) {
        arcs[n_arcs++] = Arc{ a, b, op, param };
    }
}

void CspBuilder::add_bidir_arc(uint32_t a, uint32_t b, uint32_t op, uint32_t param) {
    add_dir_arc(a, b, op, param);
    add_dir_arc(b, a, op, param);
}

void CspBuilder::add_alldiff(const uint32_t *vars, uint32_t count) {
    for (uint32_t i = 0; i < count; i++) {
        for (uint32_t j = i + 1; j < count; j++) {
            add_bidir_arc(vars[i], vars[j], ARC_NEQ, 0);
        }
    }
}

void CspBuilder::build_csr(CspContext &ctx) {
    ctx.n_vars = n_vars;
    ctx.n_arcs = n_arcs;
    ctx.doms = doms;
    ctx.arcs = arcs;
    ctx.rev_head = (uint32_t *)glorp_calloc(n_vars, sizeof(uint32_t));
    ctx.rev_cnt  = (uint32_t *)glorp_calloc(n_vars, sizeof(uint32_t));
    ctx.rev_arcs = (uint32_t *)glorp_malloc(sizeof(uint32_t) * (n_arcs + 1));
    ctx.q_cap    = n_arcs + 16;
    ctx.queue    = (uint32_t *)glorp_malloc(sizeof(uint32_t) * ctx.q_cap);
    ctx.in_q     = (uint8_t *)glorp_calloc(n_arcs + 1, sizeof(uint8_t));
    ctx.revisions = 0;
    ctx.wipeouts  = 0;

    for (uint32_t i = 0; i < n_arcs; i++) {
        ctx.rev_cnt[arcs[i].xj]++;
    }
    uint32_t sum = 0;
    for (uint32_t v = 0; v < n_vars; v++) {
        ctx.rev_head[v] = sum;
        sum += ctx.rev_cnt[v];
        ctx.rev_cnt[v] = 0;
    }
    for (uint32_t i = 0; i < n_arcs; i++) {
        uint32_t xj = arcs[i].xj;
        uint32_t pos = ctx.rev_head[xj] + ctx.rev_cnt[xj]++;
        ctx.rev_arcs[pos] = i;
    }
}

static inline uint32_t dom_val(uint64_t d) {
    return (uint32_t)__builtin_ctzll(d);
}

static bool solve_sudoku(uint64_t &acc) {
    // Hard Sudoku ("AI Escargot" / Arto Inkala-style multi-backtrack puzzle)
    static const uint8_t puzzle[81] = {
        8,0,0, 0,0,0, 0,0,0,
        0,0,3, 6,0,0, 0,0,0,
        0,7,0, 0,9,0, 2,0,0,
        0,5,0, 0,0,7, 0,0,0,
        0,0,0, 0,4,5, 7,0,0,
        0,0,0, 1,0,0, 0,3,0,
        0,0,1, 0,0,0, 0,6,8,
        0,0,8, 5,0,0, 0,1,0,
        0,9,0, 0,0,0, 4,0,0
    };

    CspBuilder b;
    b.init(81, (1ULL << 9) - 1ULL, 2000);
    for (uint32_t i = 0; i < 81; i++) {
        if (puzzle[i] != 0) b.doms[i] = 1ULL << (puzzle[i] - 1);
    }
    uint32_t grp[9];
    for (uint32_t r = 0; r < 9; r++) {
        for (uint32_t c = 0; c < 9; c++) grp[c] = r * 9 + c;
        b.add_alldiff(grp, 9);
    }
    for (uint32_t c = 0; c < 9; c++) {
        for (uint32_t r = 0; r < 9; r++) grp[r] = r * 9 + c;
        b.add_alldiff(grp, 9);
    }
    for (uint32_t br = 0; br < 3; br++) {
        for (uint32_t bc = 0; bc < 3; bc++) {
            uint32_t k = 0;
            for (uint32_t dr = 0; dr < 3; dr++)
                for (uint32_t dc = 0; dc < 3; dc++)
                    grp[k++] = (br * 3 + dr) * 9 + (bc * 3 + dc);
            b.add_alldiff(grp, 9);
        }
    }

    CspContext ctx;
    b.build_csr(ctx);
    uint64_t *save = (uint64_t *)glorp_malloc(sizeof(uint64_t) * 81 * 82);
    if (!csp_mac_solve_v3(&ctx, save)) return false;

    // Verify Sudoku solution
    for (uint32_t r = 0; r < 9; r++) {
        uint32_t mask = 0;
        for (uint32_t c = 0; c < 9; c++) {
            uint64_t d = ctx.doms[r * 9 + c];
            if (__builtin_popcountll(d) != 1) return false;
            mask |= (uint32_t)d;
        }
        if (mask != 0x1FFu) return false;
    }

    acc = XXH64(ctx.doms, sizeof(uint64_t) * 81, acc ^ ctx.revisions ^ ((uint64_t)ctx.wipeouts << 32));
    return true;
}

static bool solve_nqueens(uint32_t n, uint64_t &acc) {
    CspBuilder b;
    b.init(n, (1ULL << n) - 1ULL, n * n * 2);
    for (uint32_t i = 0; i < n; i++) {
        for (uint32_t j = i + 1; j < n; j++) {
            b.add_bidir_arc(i, j, ARC_ABS_DIFF_NEQ, j - i);
        }
    }
    CspContext ctx;
    b.build_csr(ctx);
    uint64_t *save = (uint64_t *)glorp_malloc(sizeof(uint64_t) * n * (n + 2));
    if (!csp_mac_solve_v3(&ctx, save)) return false;

    for (uint32_t i = 0; i < n; i++) {
        uint32_t qi = dom_val(ctx.doms[i]);
        for (uint32_t j = i + 1; j < n; j++) {
            uint32_t qj = dom_val(ctx.doms[j]);
            int32_t diff = (int32_t)qi - (int32_t)qj;
            if (diff < 0) diff = -diff;
            if (qi == qj || (uint32_t)diff == (j - i)) return false;
        }
    }
    acc = XXH64(ctx.doms, sizeof(uint64_t) * n, acc ^ ctx.revisions ^ ((uint64_t)ctx.wipeouts << 32));
    return true;
}

static bool solve_job_shop(uint64_t &acc) {
    // 10 tasks across horizon 0..27 with precedence + disjunctive machine constraints
    const uint32_t dur[10] = { 3, 4, 2, 5, 3, 4, 2, 3, 4, 2 };
    CspBuilder b;
    b.init(10, (1ULL << 26) - 1ULL, 256);
    for (uint32_t i = 0; i < 10; i++) {
        // Release/deadline trimming
        uint64_t mask = 0;
        for (uint32_t t = 0; t + dur[i] <= 24; t++) mask |= (1ULL << t);
        b.doms[i] = mask;
    }
    // Precedence chains: (0->1->2->3), (4->5->6), (7->8->9)
    // ARC_LT_OFFSET(a, b, dur_a): a + dur_a <= b; inverse for b: b + (-dur_a) <= a?
    // Wait: ARC_LT_OFFSET checks vi + param <= vj. To enforce t_a + d_a <= t_b:
    //   arc(a->b): t_a + d_a <= t_b (param = +d_a)
    //   arc(b->a): t_b + (-d_a) ... wait: t_a + d_a <= t_b <=> t_b - d_a >= t_a! That's GE not LE.
    // So use NOT_OVERLAP for machines + precedence using shifted domains or forward arc + tight bounds!
    // Even better: add precedence with negative param check? No, NOT_OVERLAP is symmetric!
    // Let's enforce t_a + d_a <= t_b via both: t_a <= 24 - d_a - d_b and disjunctive NOT_OVERLAP + release windows!
    b.doms[0] &= 0x3FULL;          // task 0 starts in [0..5]
    b.doms[1] &= 0xFF8ULL;         // task 1 starts in [3..11]
    b.doms[2] &= 0xFFF80ULL;       // task 2 starts in [7..19]
    b.doms[3] &= 0xFFFE00ULL;      // task 3 starts in [9..23]
    b.doms[4] &= 0x1FULL;          // task 4 starts in [0..4]
    b.doms[5] &= 0x3FF8ULL;        // task 5 starts in [3..13]

    // Precedence forward arcs: t_a + dur[a] <= t_b
    b.add_dir_arc(0, 1, ARC_LT_OFFSET, dur[0]);
    b.add_dir_arc(1, 2, ARC_LT_OFFSET, dur[1]);
    b.add_dir_arc(2, 3, ARC_LT_OFFSET, dur[2]);
    b.add_dir_arc(4, 5, ARC_LT_OFFSET, dur[4]);
    b.add_dir_arc(5, 6, ARC_LT_OFFSET, dur[5]);
    b.add_dir_arc(7, 8, ARC_LT_OFFSET, dur[7]);
    b.add_dir_arc(8, 9, ARC_LT_OFFSET, dur[8]);

    // Machine 1 clique: {0, 4, 7, 2} cannot overlap
    const uint32_t m1[4] = { 0, 4, 7, 2 };
    for (uint32_t i = 0; i < 4; i++) {
        for (uint32_t j = i + 1; j < 4; j++) {
            uint32_t a = m1[i], c = m1[j];
            b.add_dir_arc(a, c, ARC_NOT_OVERLAP, dur[a] | (dur[c] << 16));
            b.add_dir_arc(c, a, ARC_NOT_OVERLAP, dur[c] | (dur[a] << 16));
        }
    }
    // Machine 2 clique: {1, 5, 8, 3, 6, 9}
    const uint32_t m2[6] = { 1, 5, 8, 3, 6, 9 };
    for (uint32_t i = 0; i < 6; i++) {
        for (uint32_t j = i + 1; j < 6; j++) {
            uint32_t a = m2[i], c = m2[j];
            b.add_dir_arc(a, c, ARC_NOT_OVERLAP, dur[a] | (dur[c] << 16));
            b.add_dir_arc(c, a, ARC_NOT_OVERLAP, dur[c] | (dur[a] << 16));
        }
    }

    CspContext ctx;
    b.build_csr(ctx);
    uint64_t *save = (uint64_t *)glorp_malloc(sizeof(uint64_t) * 10 * 12);
    if (!csp_mac_solve_v3(&ctx, save)) return false;

    acc = XXH64(ctx.doms, sizeof(uint64_t) * 10, acc ^ ctx.revisions ^ ((uint64_t)ctx.wipeouts << 32));
    return true;
}

uint64_t run_csp_suite(uint32_t &fail_mask) {
    uint64_t acc = 0x414333435350ULL;
    fail_mask = 0;
    if (!solve_sudoku(acc))       fail_mask |= (1u << 0);
    if (!solve_nqueens(12, acc))  fail_mask |= (1u << 1);
    if (!solve_nqueens(14, acc))  fail_mask |= (1u << 2);
    if (!solve_job_shop(acc))     fail_mask |= (1u << 3);
    return acc;
}

} // namespace csp
