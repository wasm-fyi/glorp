module liveness;

import core.simd;
import ir_types;

@nogc nothrow:

/// Compute per-block use/def sets, backward dataflow liveness fixed-point via SIMD128,
/// and loop-depth weighted Chaitin spill costs for every virtual temporary.
void computeLiveness(RegAllocWorkspace* ws) {
    int nb = ws.num_blocks;
    int nr = ws.num_regs;

    for (int r = 0; r < nr; ++r) {
        ws.spill_cost[r] = 0.0;
        ws.def_count[r] = 0;
        ws.use_count[r] = 0;
    }

    // 1. Build use[B], def[B], and loop-weighted spill costs
    for (int b = 0; b < nb; ++b) {
        BasicBlock* bb = &ws.blocks[b];
        bb.use_set.clear();
        bb.def_set.clear();
        bb.live_in.clear();
        bb.live_out.clear();

        double weight = 1.0;
        for (int d = 0; d < bb.loop_depth; ++d) {
            weight *= 8.0;
        }

        int start = bb.first_instr;
        int end = start + bb.instr_count;
        for (int i = start; i < end; ++i) {
            const Instr* ins = &ws.instrs[i];
            if (ins.dead || ins.op == OP_NOP) continue;

            // Uses first (before def of the same instruction)
            if (ins.src0 != NO_REG) {
                int r = ins.src0;
                ws.use_count[r]++;
                ws.spill_cost[r] += weight;
                if (!bb.def_set.test(r)) {
                    bb.use_set.set(r);
                }
            }
            if (ins.src1 != NO_REG) {
                int r = ins.src1;
                ws.use_count[r]++;
                ws.spill_cost[r] += weight;
                if (!bb.def_set.test(r)) {
                    bb.use_set.set(r);
                }
            }

            // Defs
            if (ins.dst != NO_REG) {
                int r = ins.dst;
                ws.def_count[r]++;
                ws.spill_cost[r] += weight;
                bb.def_set.set(r);
            }

            // OP_CALL implicitly defines/clobbers caller-saved physical registers
            if (ins.op == OP_CALL) {
                for (int cs = 0; cs < ws.num_caller_saved; ++cs) {
                    bb.def_set.set(cs);
                }
            }
        }
    }

    // Spill temps get very high spill cost so allocator avoids re-spilling tiny live ranges
    for (int r = ws.num_pregs; r < nr; ++r) {
        if (ws.is_spill_temp[r] != 0) {
            ws.spill_cost[r] = 1.0e9;
        }
    }

    // 2. Iterative backward dataflow fixed-point over SIMD128 BitSet256 vectors
    bool changed = true;
    int iters = 0;
    while (changed && iters < 64) {
        changed = false;
        iters++;

        for (int b = nb - 1; b >= 0; --b) {
            BasicBlock* bb = &ws.blocks[b];
            BitSet256 new_out;
            new_out.clear();

            for (int s = 0; s < bb.num_succ; ++s) {
                int succ_id = bb.succ[s];
                if (succ_id >= 0 && succ_id < nb) {
                    new_out.orWith(ws.blocks[succ_id].live_in);
                }
            }

            // new_in = use | (new_out & ~def)  using SIMD128 vector ops
            BitSet256 new_in = new_out;
            new_in.andNotWith(bb.def_set);
            new_in.orWith(bb.use_set);

            if (!new_out.equals(bb.live_out) || !new_in.equals(bb.live_in)) {
                bb.live_out = new_out;
                bb.live_in = new_in;
                changed = true;
            }
        }
    }

    ws.stats.liveness_iters += iters;
}
