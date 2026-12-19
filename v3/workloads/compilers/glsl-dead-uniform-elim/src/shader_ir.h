#ifndef SHADER_IR_H
#define SHADER_IR_H

#include <stdint.h>

typedef enum {
    SOP_UNIFORM = 0,
    SOP_INPUT = 1,
    SOP_CONST = 2,
    SOP_ADD = 3,
    SOP_MUL = 4,
    SOP_MAD = 5,
    SOP_DOT3 = 6,
    SOP_DOT4 = 7,
    SOP_SWIZZLE = 8,
    SOP_CONSTRUCT = 9,  /* vec4(src0.x, src0.y, src1.x, src1.y) or lane mux */
    SOP_OUTPUT = 10
} ShaderOp;

/* 24-byte ABI shared with src/liveness_v3.wat */
typedef struct {
    uint8_t op;
    uint8_t write_mask; /* 4-bit .xyzw mask */
    uint8_t swiz[4];    /* lane map 0..3 for SOP_SWIZZLE / SOP_CONSTRUCT */
    uint16_t slot;      /* uniform binding id or output stage id */
    int32_t src0;
    int32_t src1;
    int32_t src2;
    uint32_t flags;     /* bit 0 = output enabled in pipeline state */
} ShaderInsn;

typedef struct {
    ShaderInsn insns[128];
    int32_t num_insns;
    uint32_t live_uniform_mask;
    uint8_t uniform_lanes[16];
    int32_t live_insn_count;
} ShaderProgram;

void fold_algebraic_swizzles(ShaderProgram *prog);
void run_dead_uniform_elim(ShaderProgram *prog);

/* Wasm 3.0 multi-memory + branch-hinting backward-slice pass in src/liveness_v3.wat */
extern void liveness_mem_reset(void);
extern int32_t liveness_backward_slice(const ShaderInsn *insns, int32_t count);
extern uint32_t liveness_get_mask(int32_t idx);

#endif
