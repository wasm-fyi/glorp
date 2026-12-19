#include "shader_ir.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static int32_t emit(ShaderProgram *p, ShaderOp op, uint8_t wmask,
                    uint8_t s0, uint8_t s1, uint8_t s2, uint8_t s3,
                    uint16_t slot, int32_t src0, int32_t src1, int32_t src2, uint32_t flags) {
    int32_t id = p->num_insns++;
    ShaderInsn *in = &p->insns[id];
    in->op = (uint8_t)op;
    in->write_mask = wmask;
    in->swiz[0] = s0; in->swiz[1] = s1; in->swiz[2] = s2; in->swiz[3] = s3;
    in->slot = slot;
    in->src0 = src0;
    in->src1 = src1;
    in->src2 = src2;
    in->flags = flags;
    return id;
}

static void build_shader(ShaderProgram *p, int variant) {
    memset(p, 0, sizeof(*p));

    /* Uniforms */
    int32_t u_pos_mtx  = emit(p, SOP_UNIFORM, 15, 0,1,2,3, 0, -1,-1,-1, 0);
    int32_t u_albedo   = emit(p, SOP_UNIFORM, 15, 0,1,2,3, 1, -1,-1,-1, 0);
    int32_t u_fog      = emit(p, SOP_UNIFORM, 15, 0,1,2,3, 2, -1,-1,-1, 0); /* dead if fog off */
    int32_t u_debug    = emit(p, SOP_UNIFORM, 15, 0,1,2,3, 3, -1,-1,-1, 0); /* only feeds disabled output */
    int32_t u_tint     = emit(p, SOP_UNIFORM, 15, 0,1,2,3, 4, -1,-1,-1, 0);
    int32_t u_light    = emit(p, SOP_UNIFORM, 15, 0,1,2,3, 5, -1,-1,-1, 0);

    /* Vertex / fragment inputs */
    int32_t v_pos      = emit(p, SOP_INPUT, 15, 0,1,2,3, 0, -1,-1,-1, 0);
    int32_t v_norm     = emit(p, SOP_INPUT, 15, 0,1,2,3, 1, -1,-1,-1, 0);
    int32_t v_uv       = emit(p, SOP_INPUT, 15, 0,1,2,3, 2, -1,-1,-1, 0);

    /* Chained swizzles (algebraic folding: .bgra -> .abgr = (.w, .r, .g, .b) => 3,0,1,2 etc.) */
    int32_t sw1 = emit(p, SOP_SWIZZLE, 15, 2,1,0,3, 0, u_albedo, -1, -1, 0); /* .bgra */
    int32_t sw2 = emit(p, SOP_SWIZZLE, 15, 2,1,0,3, 0, sw1, -1, -1, 0);      /* .bgra -> .rgba identity! */
    int32_t lit = emit(p, SOP_DOT3, 15, 0,1,2,3, 0, v_norm, u_light, -1, 0);
    int32_t col = emit(p, SOP_MAD, 15, 0,1,2,3, 0, sw2, lit, u_tint, 0);

    /* Construct packed output from col.xy and u_fog.zw (where .w may be dead!) */
    int32_t pack = emit(p, SOP_CONSTRUCT, 15, 0,1,2,3, 0, col, u_fog, -1, 0);

    /* Dead debug branch */
    int32_t dbg_mul = emit(p, SOP_MUL, 15, 0,1,2,3, 0, u_debug, v_uv, -1, 0);
    emit(p, SOP_OUTPUT, 15, 0,1,2,3, 2, dbg_mul, -1, -1, 0 /* disabled */);

    /* Transform position */
    int32_t xform = emit(p, SOP_MUL, 15, 0,1,2,3, 0, u_pos_mtx, v_pos, -1, 0);
    emit(p, SOP_OUTPUT, (variant & 1) ? 7 : 15, 0,1,2,3, 0, xform, -1, -1, 1);

    /* Stage color output: variant controls whether .a / .rgb / .rg is live */
    uint8_t color_mask = (variant == 0) ? 7 /* .rgb */ : ((variant == 1) ? 3 /* .rg */ : 15 /* .rgba */);
    int32_t final_src = (variant == 2) ? pack : col;
    emit(p, SOP_OUTPUT, color_mask, 0,1,2,3, 1, final_src, -1, -1, 1);
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    liveness_mem_reset();

    uint64_t acc = 0x9e3779b97f4a7c15ULL;
    ShaderProgram *prog = (ShaderProgram *)glorp_calloc(1, sizeof(ShaderProgram));

    for (int round = 0; round < 200; round++) {
        for (int v = 0; v < 4; v++) {
            build_shader(prog, v);
            run_dead_uniform_elim(prog);
            acc = XXH64(prog->insns, (size_t)prog->num_insns * sizeof(ShaderInsn), acc ^ prog->live_uniform_mask);
            acc = XXH64(prog->uniform_lanes, sizeof(prog->uniform_lanes), acc + (uint64_t)prog->live_insn_count + (uint64_t)round);
        }
    }
    return acc;
}
