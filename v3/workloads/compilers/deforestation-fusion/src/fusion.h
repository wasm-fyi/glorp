#ifndef FUSION_H
#define FUSION_H

#include <stdint.h>
#include <stddef.h>

typedef enum {
    ST_ENUM_FROM_TO = 0,
    ST_MAP = 1,
    ST_FILTER = 2,
    ST_TAKE = 3,
    ST_FOLDR = 4,
    ST_FUSED_BUILD = 5
} StreamKind;

typedef enum {
    FN_MUL_ADD = 0,   /* x * a + b */
    FN_XOR_SHIFT = 1, /* (x ^ a) + (x >> 1) */
    FN_SQUARE_MOD = 2,/* (x * x + a) & 0xffff */
    PRED_MOD_NZ = 3,  /* (x % a) != 0 */
    PRED_EVEN_OR_LT = 4,
    FOLD_SUM_HASH = 5 /* acc * 131 + x */
} KernelOp;

typedef struct StreamNode {
    StreamKind kind;
    KernelOp op;
    int32_t arg0;
    int32_t arg1;
    struct StreamNode *child;
    uint32_t est_cells;
} StreamNode;

/* Flat fused stage read by gc_stream_rt.wat (16 bytes each):
 *   0: stage_kind (1=MAP, 2=FILTER, 3=TAKE)
 *   4: kernel_slot (0..3)
 *   8: arg0
 *  12: arg1
 */
typedef struct {
    uint32_t kind;
    uint32_t kernel_slot;
    int32_t  arg0;
    int32_t  arg1;
} FlatFusedStage;

/* Flat pipeline descriptor (24 bytes):
 *   0: lo
 *   4: hi
 *   8: stage_offset
 *  12: n_stages
 *  16: fold_init
 *  20: expected_unfused_cells
 */
typedef struct {
    int32_t  lo;
    int32_t  hi;
    uint32_t stage_offset;
    uint32_t n_stages;
    int32_t  fold_init;
    uint32_t unfused_cells;
} FlatPipelineDesc;

__attribute__((import_module("gc_stream"), import_name("run_fused_and_check")))
uint64_t gc_run_fused_and_check(uint32_t pipes_ptr, uint32_t n_pipes,
                                uint32_t stages_ptr);

uint32_t run_deforestation_fusion(void);

#endif
