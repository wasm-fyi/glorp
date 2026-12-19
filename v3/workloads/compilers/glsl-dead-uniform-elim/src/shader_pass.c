#include "shader_ir.h"

void fold_algebraic_swizzles(ShaderProgram *prog) {
    for (int i = 0; i < prog->num_insns; i++) {
        ShaderInsn *in = &prog->insns[i];
        if (in->op != SOP_SWIZZLE || in->src0 < 0 || in->src0 >= i) continue;
        const ShaderInsn *src = &prog->insns[in->src0];
        if (src->op == SOP_SWIZZLE) {
            uint8_t composed[4];
            for (int lane = 0; lane < 4; lane++) {
                composed[lane] = src->swiz[in->swiz[lane] & 3u];
            }
            for (int lane = 0; lane < 4; lane++) in->swiz[lane] = composed[lane];
            in->src0 = src->src0;
        }
        /* Identity swizzle .xyzw elimination: convert to passthrough if .xyzw */
        if (in->swiz[0] == 0 && in->swiz[1] == 1 && in->swiz[2] == 2 && in->swiz[3] == 3) {
            in->flags |= 2u; /* mark algebraic identity */
        }
    }
}

void run_dead_uniform_elim(ShaderProgram *prog) {
    fold_algebraic_swizzles(prog);
    prog->live_insn_count = liveness_backward_slice(prog->insns, prog->num_insns);
    prog->live_uniform_mask = 0;
    for (int u = 0; u < 16; u++) prog->uniform_lanes[u] = 0;

    for (int i = 0; i < prog->num_insns; i++) {
        uint32_t m = liveness_get_mask(i);
        prog->insns[i].write_mask = (uint8_t)m;
        if (m != 0 && prog->insns[i].op == SOP_UNIFORM) {
            uint16_t slot = prog->insns[i].slot & 15u;
            prog->live_uniform_mask |= (1u << slot);
            prog->uniform_lanes[slot] |= (uint8_t)m;
        }
    }
}
