#include "loop_ir.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static void build_test_nest(LoopNest *nest, int variant) {
    memset(nest, 0, sizeof(*nest));

    /* Loop 0: producer A[i] = B[i] * 0.5 + C[i] */
    nest->loops[0].id = 0;
    nest->loops[0].lo = 4;
    nest->loops[0].hi = 100;
    nest->loops[0].num_stmts = 1;
    nest->loops[0].stmts[0] = (LoopStmt){ST_FMA, 0, 1, 2, 0, 0, 0, 0.5f, 0};

    /* Loop 1: consumer D[i] = A[i] * 0.25 + E[i] (legal to fuse!) */
    nest->loops[1].id = 1;
    nest->loops[1].lo = 4;
    nest->loops[1].hi = 100;
    nest->loops[1].num_stmts = 1;
    nest->loops[1].stmts[0] = (LoopStmt){ST_FMA, 3, 0, 4, 0, 0, 0, 0.25f, 0};

    /* Loop 2: fusion-illegal backward stencil F[i] = D[i + 4] * 0.5 (reads future D[i+4]!) */
    nest->loops[2].id = 2;
    nest->loops[2].lo = 4;
    nest->loops[2].hi = 100;
    nest->loops[2].num_stmts = 1;
    nest->loops[2].stmts[0] = (LoopStmt){ST_SCALE, 5, 3, 0, 0, 4, 0, 0.5f, 0};

    /* Loop 3: high stream-pressure independent loop needing cache fission (6 distinct arrays) */
    nest->loops[3].id = 3;
    nest->loops[3].lo = 4;
    nest->loops[3].hi = 100;
    nest->loops[3].num_stmts = 4;
    nest->loops[3].stmts[0] = (LoopStmt){ST_ADD, 6, 1, 2, 0, 0, 0, 1.0f, 0};
    nest->loops[3].stmts[1] = (LoopStmt){ST_FMA, 7, 4, 5, 0, 0, 0, 0.5f, 0};
    nest->loops[3].stmts[2] = (LoopStmt){ST_ADD, 6, 6, 7, 0, 0, 0, 1.0f, 0};
    nest->loops[3].stmts[3] = (LoopStmt){ST_SCALE, 7, 6, 0, 0, 0, 0, 0.25f, 0};

    if (variant & 1) {
        /* Make Loop 2 backward offset 0 so it becomes fusion-legal too */
        nest->loops[2].stmts[0].src_a_off = 0;
    }
    nest->num_loops = 4;
}

static void init_arrays(float arrays[8][128], uint32_t seed) {
    /* Exact small integer/dyadic values so relaxed FMA == mul+add bit-for-bit */
    for (int a = 0; a < 8; a++) {
        for (int i = 0; i < 128; i++) {
            int32_t q = ((a * 13 + i * 7 + (int32_t)seed) & 15) - 7;
            arrays[a][i] = (float)q * 0.25f;
        }
    }
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t acc = 0x9e3779b97f4a7c15ULL;

    float orig_arr[8][128];
    float opt_arr[8][128];

    for (int round = 0; round < 32; round++) {
        for (int v = 0; v < 2; v++) {
            LoopNest orig_nest;
            LoopNest opt_nest;
            build_test_nest(&orig_nest, v);
            memcpy(&opt_nest, &orig_nest, sizeof(LoopNest));

            optimize_loop_nest(&opt_nest, 3 /* cache stream budget */);

            init_arrays(orig_arr, (uint32_t)(round * 5 + v));
            memcpy(opt_arr, orig_arr, sizeof(orig_arr));

            exec_loop_nest_relaxed(&orig_nest, orig_arr);
            exec_loop_nest_relaxed(&opt_nest, opt_arr);

            int mismatch = (memcmp(orig_arr, opt_arr, sizeof(orig_arr)) != 0) ? 1 : 0;
            uint32_t meta[5] = {
                (uint32_t)opt_nest.num_loops,
                (uint32_t)opt_nest.fusions_done,
                (uint32_t)opt_nest.fusions_rejected,
                (uint32_t)opt_nest.fissions_done,
                (uint32_t)mismatch
            };
            acc = XXH64(opt_arr, sizeof(opt_arr), acc);
            acc = XXH64(meta, sizeof(meta), acc ^ (uint64_t)(round * 19 + v));
        }
    }
    return acc;
}
