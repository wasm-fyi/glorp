#include "fusion.h"
#include "glorp_shim.h"
#include "xxhash.h"

static StreamNode *mk_node(StreamKind k, KernelOp op, int32_t a0, int32_t a1, StreamNode *ch) {
    StreamNode *n = (StreamNode *)glorp_calloc(1u, sizeof(StreamNode));
    n->kind = k;
    n->op = op;
    n->arg0 = a0;
    n->arg1 = a1;
    n->child = ch;
    return n;
}

/* Foldr/Build Fusion Pass:
 * Recursively fuses foldr(c, n, map/filter/take(..., build g)) into a flat zero-allocation
 * producer/consumer composition while counting eliminated intermediate cons cells.
 */
static void deforest_pipeline(const StreamNode *root, FlatPipelineDesc *out_pipe,
                              FlatFusedStage *stages, uint32_t *stage_cursor) {
    const StreamNode *stack[16];
    uint32_t depth = 0u;
    const StreamNode *cur = root;
    uint32_t unfused_cells = 0u;
    int32_t lo = 0, hi = 0;
    int32_t fold_init = 0;

    while (cur) {
        if (cur->kind == ST_FOLDR) {
            fold_init = cur->arg0;
        } else if (cur->kind == ST_ENUM_FROM_TO) {
            lo = cur->arg0;
            hi = cur->arg1;
            uint32_t len = (hi >= lo) ? (uint32_t)(hi - lo + 1) : 0u;
            unfused_cells += len;
            break;
        } else {
            if (depth < 16u) stack[depth++] = cur;
        }
        cur = cur->child;
    }

    uint32_t base_len = (hi >= lo) ? (uint32_t)(hi - lo + 1) : 0u;
    out_pipe->lo = lo;
    out_pipe->hi = hi;
    out_pipe->fold_init = fold_init;
    out_pipe->stage_offset = *stage_cursor;

    /* Emit stages bottom-up (producer -> consumer order) */
    uint32_t n_stages = 0u;
    for (int32_t i = (int32_t)depth - 1; i >= 0; i--) {
        const StreamNode *s = stack[i];
        unfused_cells += base_len;
        FlatFusedStage *fs = &stages[(*stage_cursor)++];
        fs->kind = (uint32_t)s->kind;
        fs->kernel_slot = (uint32_t)s->op & 3u;
        fs->arg0 = s->arg0;
        fs->arg1 = s->arg1;
        n_stages++;
    }
    out_pipe->n_stages = n_stages;
    out_pipe->unfused_cells = unfused_cells;
}

uint32_t run_deforestation_fusion(void) {
    enum { N_PIPES = 10 };
    FlatPipelineDesc *pipes = (FlatPipelineDesc *)glorp_calloc(N_PIPES, sizeof(FlatPipelineDesc));
    FlatFusedStage *stages = (FlatFusedStage *)glorp_calloc(N_PIPES * 8u, sizeof(FlatFusedStage));
    uint32_t stage_cursor = 0u;
    uint32_t total_eliminated = 0u;

    for (uint32_t p = 0; p < N_PIPES; p++) {
        int32_t lo = (int32_t)(p * 3u + 1u);
        int32_t hi = lo + 40 + (int32_t)(p * 4u);
        StreamNode *s = mk_node(ST_ENUM_FROM_TO, FN_MUL_ADD, lo, hi, NULL);
        s = mk_node(ST_MAP, FN_MUL_ADD, (int32_t)(p + 3u), (int32_t)(p * 7u + 1u), s);
        s = mk_node(ST_FILTER, PRED_MOD_NZ, (int32_t)((p & 3u) + 2u), 0, s);
        s = mk_node(ST_MAP, FN_XOR_SHIFT, (int32_t)(0x5au + p), 0, s);
        s = mk_node(ST_MAP, FN_SQUARE_MOD, (int32_t)(p + 11u), 0, s);
        s = mk_node(ST_TAKE, FN_MUL_ADD, 18 + (int32_t)p, 0, s);
        s = mk_node(ST_FOLDR, FOLD_SUM_HASH, (int32_t)(p * 17u + 5u), 0, s);

        deforest_pipeline(s, &pipes[p], stages, &stage_cursor);
        total_eliminated += pipes[p].unfused_cells;
    }

    uint64_t gc_res = gc_run_fused_and_check(
        (uint32_t)(uintptr_t)pipes, N_PIPES, (uint32_t)(uintptr_t)stages
    );

    uint32_t plan_hash = XXH32(stages, stage_cursor * sizeof(FlatFusedStage), 0x46555345u);
    uint32_t lo32 = (uint32_t)(gc_res & 0xffffffffu);
    uint32_t hi32 = (uint32_t)(gc_res >> 32);
    return plan_hash ^ lo32 ^ hi32 ^ (total_eliminated * 2654435761u);
}
