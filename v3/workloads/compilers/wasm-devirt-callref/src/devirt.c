#include "devirt.h"
#include "glorp_shim.h"

void build_devirt_program(DevirtProgram* prog, uint64_t seed) {
    prog->n_funcs = 16;
    prog->n_insns = 0;
    prog->devirt_count = 0;
    prog->poly_count = 0;
    for (uint32_t i = 0; i < MAX_NODES; i++) prog->flow_mask[i] = 0;
    for (uint32_t i = 0; i < MAX_SIGS; i++) prog->sig_table_mask[i] = 0;

    for (uint32_t f = 0; f < prog->n_funcs; f++) {
        prog->funcs[f].fn_id = (uint16_t)f;
        prog->funcs[f].sig_id = (uint16_t)(f % 4);
        prog->funcs[f].insn_start = 0;
        prog->funcs[f].insn_count = 0;
    }

    uint64_t rng = seed;
    for (uint32_t f = 0; f < prog->n_funcs; f++) {
        prog->funcs[f].insn_start = prog->n_insns;

        uint32_t base = (f * 12u) + 1u;
        uint32_t target_a = (f + 1u) % prog->n_funcs;
        uint32_t target_b = (target_a + 4u) % prog->n_funcs; /* same sig_id! */

        /* Node base+0 <- ref.func target_a */
        prog->insns[prog->n_insns++] = (IrInsn){IR_REF_FUNC, prog->funcs[target_a].sig_id, (uint16_t)(base + 0), (uint16_t)target_a, 0, -1};
        /* Node base+1 <- copy(base+0) */
        prog->insns[prog->n_insns++] = (IrInsn){IR_COPY, prog->funcs[target_a].sig_id, (uint16_t)(base + 1), (uint16_t)(base + 0), 0, -1};
        /* Call site 0 (monomorphic!): call_ref(base+1) -> devirtualizable! */
        prog->insns[prog->n_insns++] = (IrInsn){IR_CALL_REF, prog->funcs[target_a].sig_id, (uint16_t)(base + 2), (uint16_t)(base + 1), 0, -1};

        uint64_t r = glorp_splitmix64(&rng);
        if ((r & 3u) != 0u) {
            /* Monomorphic tail-call chain via phi(base+1, base+1) -> devirtualizable! */
            prog->insns[prog->n_insns++] = (IrInsn){IR_PHI, prog->funcs[target_a].sig_id, (uint16_t)(base + 3), (uint16_t)(base + 1), (uint16_t)(base + 0), -1};
            prog->insns[prog->n_insns++] = (IrInsn){IR_RETURN_CALL_REF, prog->funcs[target_a].sig_id, (uint16_t)(base + 4), (uint16_t)(base + 3), 0, -1};
        } else {
            /* Polymorphic: ref.func target_b flows into table & phi -> stays call_ref! */
            prog->insns[prog->n_insns++] = (IrInsn){IR_REF_FUNC, prog->funcs[target_b].sig_id, (uint16_t)(base + 5), (uint16_t)target_b, 0, -1};
            prog->insns[prog->n_insns++] = (IrInsn){IR_TABLE_SET, prog->funcs[target_a].sig_id, 0, (uint16_t)(base + 0), 0, -1};
            prog->insns[prog->n_insns++] = (IrInsn){IR_TABLE_SET, prog->funcs[target_b].sig_id, 0, (uint16_t)(base + 5), 0, -1};
            prog->insns[prog->n_insns++] = (IrInsn){IR_TABLE_GET, prog->funcs[target_a].sig_id, (uint16_t)(base + 6), 0, 0, -1};
            prog->insns[prog->n_insns++] = (IrInsn){IR_PHI, prog->funcs[target_a].sig_id, (uint16_t)(base + 7), (uint16_t)(base + 1), (uint16_t)(base + 6), -1};
            prog->insns[prog->n_insns++] = (IrInsn){IR_RETURN_CALL_REF, prog->funcs[target_a].sig_id, (uint16_t)(base + 8), (uint16_t)(base + 7), 0, -1};
        }

        prog->funcs[f].insn_count = prog->n_insns - prog->funcs[f].insn_start;
    }
}

static uint32_t propagate_step(DevirtProgram* prog, uint32_t pass) {
    bool changed = false;
    for (uint32_t i = 0; i < prog->n_insns; i++) {
        const IrInsn* ins = &prog->insns[i];
        uint32_t m = 0;
        switch (ins->op) {
            case IR_REF_FUNC:
                m = 1u << (ins->src0 & 31u);
                if ((prog->flow_mask[ins->dst_node] & m) != m) {
                    prog->flow_mask[ins->dst_node] |= m;
                    changed = true;
                }
                break;
            case IR_COPY:
                m = prog->flow_mask[ins->src0];
                if ((prog->flow_mask[ins->dst_node] & m) != m) {
                    prog->flow_mask[ins->dst_node] |= m;
                    changed = true;
                }
                break;
            case IR_PHI:
                m = prog->flow_mask[ins->src0] | prog->flow_mask[ins->src1];
                if ((prog->flow_mask[ins->dst_node] & m) != m) {
                    prog->flow_mask[ins->dst_node] |= m;
                    changed = true;
                }
                break;
            case IR_TABLE_SET:
                m = prog->flow_mask[ins->src0];
                if ((prog->sig_table_mask[ins->sig_id] & m) != m) {
                    prog->sig_table_mask[ins->sig_id] |= m;
                    changed = true;
                }
                break;
            case IR_TABLE_GET:
                m = prog->sig_table_mask[ins->sig_id];
                if ((prog->flow_mask[ins->dst_node] & m) != m) {
                    prog->flow_mask[ins->dst_node] |= m;
                    changed = true;
                }
                break;
            default:
                break;
        }
    }
    if (changed && pass < 32u) {
        __attribute__((musttail)) return propagate_step(prog, pass + 1u);
    }
    return pass;
}

uint32_t run_devirt_pass(DevirtProgram* prog, DispatchSite* sites, uint32_t max_sites) {
    uint32_t iters = propagate_step(prog, 1u);
    uint32_t n_sites = 0;

    for (uint32_t i = 0; i < prog->n_insns; i++) {
        IrInsn* ins = &prog->insns[i];
        if (ins->op == IR_CALL_REF || ins->op == IR_RETURN_CALL_REF) {
            uint32_t m = prog->flow_mask[ins->src0];
            uint32_t cnt = (uint32_t)__builtin_popcount(m);
            if (cnt == 1u) {
                int32_t target = __builtin_ctz(m);
                ins->op = (ins->op == IR_CALL_REF) ? IR_DIRECT_CALL : IR_RETURN_CALL;
                ins->target_fn = target;
                prog->devirt_count++;
                if (n_sites < max_sites) {
                    sites[n_sites++] = (DispatchSite){0u, (uint32_t)target + i};
                }
            } else {
                prog->poly_count++;
                if (n_sites < max_sites) {
                    sites[n_sites++] = (DispatchSite){1u, m ^ i};
                }
            }
        }
    }

    return (n_sites << 8) ^ iters;
}
