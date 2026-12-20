module rewriter;

import ir_types;
import liveness;
import interference;
import irc_allocator;

@nogc nothrow:

/// Rewrite CFG IR to insert OP_SPILL_LOAD before every use and OP_SPILL_STORE after every def
/// of every actually spilled virtual register, introducing tiny-live-range reload temporaries.
bool rewriteSpilledProgram(RegAllocWorkspace* ws) {
    if (ws.spilled_top == 0) return true;

    ubyte[MAX_REGS] is_spilled = 0;
    for (int i = 0; i < ws.spilled_top; ++i) {
        int v = ws.spilled_nodes[i];
        is_spilled[v] = 1;
        ws.spill_slot[v] = ws.next_stack_slot++;
        ws.stats.total_spills++;
    }
    ws.stats.stack_slots = ws.next_stack_slot;

    int out_n = 0;
    for (int b = 0; b < ws.num_blocks; ++b) {
        BasicBlock* bb = &ws.blocks[b];
        int old_start = bb.first_instr;
        int old_end = old_start + bb.instr_count;
        int new_start = out_n;

        for (int i = old_start; i < old_end; ++i) {
            Instr ins = ws.instrs[i];
            if (ins.dead || ins.op == OP_NOP) continue;

            // Reload spilled src0
            if (ins.src0 != NO_REG && is_spilled[ins.src0] != 0) {
                int old_r = ins.src0;
                if (ws.num_regs >= MAX_REGS || out_n + 2 >= MAX_INSTRS) return false;
                int tmp = ws.num_regs++;
                ws.is_spill_temp[tmp] = 1;

                Instr ld;
                ld.op = OP_SPILL_LOAD;
                ld.dst = cast(short)tmp;
                ld.src0 = NO_REG;
                ld.src1 = NO_REG;
                ld.imm = cast(short)ws.spill_slot[old_r];
                ld.dead = 0;
                ws.rewrite_buf[out_n++] = ld;

                ins.src0 = cast(short)tmp;
                // If src1 is the exact same spilled reg in the same instruction, reuse tmp!
                if (ins.src1 == old_r) {
                    ins.src1 = cast(short)tmp;
                }
            }

            // Reload spilled src1 (if distinct from src0)
            if (ins.src1 != NO_REG && is_spilled[ins.src1] != 0) {
                int old_r = ins.src1;
                if (ws.num_regs >= MAX_REGS || out_n + 2 >= MAX_INSTRS) return false;
                int tmp = ws.num_regs++;
                ws.is_spill_temp[tmp] = 1;

                Instr ld;
                ld.op = OP_SPILL_LOAD;
                ld.dst = cast(short)tmp;
                ld.src0 = NO_REG;
                ld.src1 = NO_REG;
                ld.imm = cast(short)ws.spill_slot[old_r];
                ld.dead = 0;
                ws.rewrite_buf[out_n++] = ld;

                ins.src1 = cast(short)tmp;
            }

            // Handle spilled dst
            int spilled_dst_orig = NO_REG;
            int dst_tmp = NO_REG;
            if (ins.dst != NO_REG && is_spilled[ins.dst] != 0) {
                spilled_dst_orig = ins.dst;
                if (ws.num_regs >= MAX_REGS || out_n + 2 >= MAX_INSTRS) return false;
                dst_tmp = ws.num_regs++;
                ws.is_spill_temp[dst_tmp] = 1;
                ins.dst = cast(short)dst_tmp;
            }

            if (out_n >= MAX_INSTRS) return false;
            ws.rewrite_buf[out_n++] = ins;

            if (spilled_dst_orig != NO_REG) {
                if (out_n >= MAX_INSTRS) return false;
                Instr st;
                st.op = OP_SPILL_STORE;
                st.dst = NO_REG;
                st.src0 = cast(short)dst_tmp;
                st.src1 = NO_REG;
                st.imm = cast(short)ws.spill_slot[spilled_dst_orig];
                st.dead = 0;
                ws.rewrite_buf[out_n++] = st;
            }
        }

        bb.first_instr = new_start;
        bb.instr_count = out_n - new_start;
    }

    for (int i = 0; i < out_n; ++i) {
        ws.instrs[i] = ws.rewrite_buf[i];
    }
    ws.num_instrs = out_n;
    return true;
}

/// Strict post-allocation verifier:
/// Checks that:
///  1. Every precolored register r < K has color[r] == r.
///  2. Every active virtual register has valid physical color in [0, K-1].
///  3. NO two interfering registers (u, v) in the interference bitmatrix share the same color!
bool verifyAllocation(const RegAllocWorkspace* ws) {
    int K = ws.num_pregs;
    int nr = ws.num_regs;

    for (int r = 0; r < K; ++r) {
        if (ws.color[r] != r) return false;
    }
    for (int r = K; r < nr; ++r) {
        if (ws.def_count[r] == 0 && ws.use_count[r] == 0) continue;
        if (ws.color[r] < 0 || ws.color[r] >= K) return false;
    }

    // Check every edge in interference bitmatrix
    for (int u = 0; u < nr; ++u) {
        int cu = ws.color[u];
        if (cu < 0) continue;
        const(uint)* words = cast(const(uint)*)&ws.adj_bitmat[u].v[0];
        foreach (w; 0 .. 8) {
            uint bits = words[w];
            while (bits != 0) {
                uint lsb = bits & (~bits + 1u);
                int bit_pos = 0;
                uint tmp = lsb;
                while ((tmp & 1u) == 0u) {
                    tmp >>= 1;
                    bit_pos++;
                }
                int v = (w << 5) + bit_pos;
                if (v != u && v < nr && ws.color[v] == cu) {
                    return false;
                }
                bits ^= lsb;
            }
        }
    }

    return true;
}

/// Top-level Chaitin-Briggs / George-Appel IRC loop:
/// Repeat (Liveness -> Build Interference -> IRC -> Spill Rewrite) until zero spills remain.
bool allocateRegisters(RegAllocWorkspace* ws) {
    ws.stats = RegAllocStats.init;
    ws.next_stack_slot = 0;
    for (int r = 0; r < MAX_REGS; ++r) {
        ws.is_spill_temp[r] = 0;
        ws.spill_slot[r] = -1;
    }

    for (int round = 0; round < 12; ++round) {
        ws.stats.rewrite_rounds++;
        computeLiveness(ws);
        buildInterferenceGraph(ws);
        runIrcPass(ws);

        if (ws.spilled_top == 0) {
            // Eliminate coalesced identity moves (color[dst] == color[src0])
            for (int i = 0; i < ws.num_instrs; ++i) {
                Instr* ins = &ws.instrs[i];
                if (ins.op == OP_MOV && ins.dst != NO_REG && ins.src0 != NO_REG) {
                    if (ws.color[ins.dst] == ws.color[ins.src0]) {
                        ins.dead = 1;
                    }
                }
            }
            bool ok = verifyAllocation(ws);
            ws.stats.verified_ok = ok ? 1 : 0;
            return ok;
        }

        if (!rewriteSpilledProgram(ws)) {
            return false;
        }
    }

    return false;
}
