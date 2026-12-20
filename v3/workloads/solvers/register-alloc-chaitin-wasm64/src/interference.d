module interference;

import core.simd;
import ir_types;

@nogc nothrow:

pragma(inline, true)
bool hasEdge(const RegAllocWorkspace* ws, int u, int v) {
    return ws.adj_bitmat[u].test(v);
}

void addEdge(RegAllocWorkspace* ws, int u, int v) {
    if (u == v || u < 0 || v < 0 || u >= ws.num_regs || v >= ws.num_regs) return;
    if (ws.adj_bitmat[u].test(v)) return;

    ws.adj_bitmat[u].set(v);
    ws.adj_bitmat[v].set(u);
    ws.stats.interference_edges++;

    // Precolored nodes do not need adjacency lists or degree increments
    // (their degree is treated as +infinity in George-Appel IRC)
    if (u >= ws.num_pregs && ws.adj_pool_top < MAX_ADJ_EDGES) {
        int idx = ws.adj_pool_top++;
        ws.adj_pool[idx].node = cast(short)v;
        ws.adj_pool[idx].next = ws.adj_head[u];
        ws.adj_head[u] = idx;
        ws.degree[u]++;
    }
    if (v >= ws.num_pregs && ws.adj_pool_top < MAX_ADJ_EDGES) {
        int idx = ws.adj_pool_top++;
        ws.adj_pool[idx].node = cast(short)u;
        ws.adj_pool[idx].next = ws.adj_head[v];
        ws.adj_head[v] = idx;
        ws.degree[v]++;
    }
}

void addMoveLink(RegAllocWorkspace* ws, int reg, int move_id) {
    if (ws.move_pool_top >= MAX_MOVE_LINKS) return;
    int idx = ws.move_pool_top++;
    ws.move_pool[idx].move_id = cast(short)move_id;
    ws.move_pool[idx].next = ws.move_head[reg];
    ws.move_head[reg] = idx;
}

/// Add interference edges between `def_reg` and every bit currently set in `live`
void addDefInterferences(RegAllocWorkspace* ws, int def_reg, const ref BitSet256 live) {
    const(uint)* words = cast(const(uint)*)&live.v[0];
    foreach (w; 0 .. 8) {
        uint bits = words[w];
        while (bits != 0) {
            uint lsb = bits & (~bits + 1u);
            // Count trailing zeros using De Bruijn / bit scan
            int bit_pos = 0;
            uint tmp = lsb;
            while ((tmp & 1u) == 0u) {
                tmp >>= 1;
                bit_pos++;
            }
            int other = (w << 5) + bit_pos;
            addEdge(ws, def_reg, other);
            bits ^= lsb;
        }
    }
}

/// Build interference bitmatrix, adjacency lists, and coalescing move worklists
/// by sweeping instructions backward within each basic block.
void buildInterferenceGraph(RegAllocWorkspace* ws) {
    int nr = ws.num_regs;
    int K = ws.num_pregs;

    ws.adj_pool_top = 0;
    ws.num_moves = 0;
    ws.move_pool_top = 0;
    ws.wl_moves_top = 0;

    for (int r = 0; r < nr; ++r) {
        ws.adj_bitmat[r].clear();
        ws.adj_head[r] = -1;
        ws.move_head[r] = -1;
        ws.alias_of[r] = r;
        if (r < K) {
            ws.node_state[r] = NODE_PRECOLORED;
            ws.degree[r] = 1_000_000;
            ws.color[r] = r;
        } else {
            ws.node_state[r] = NODE_INITIAL;
            ws.degree[r] = 0;
            ws.color[r] = -1;
        }
    }

    // Precolored physical registers pairwise interfere with each other
    for (int i = 0; i < K; ++i) {
        for (int j = i + 1; j < K; ++j) {
            ws.adj_bitmat[i].set(j);
            ws.adj_bitmat[j].set(i);
        }
    }

    for (int b = 0; b < ws.num_blocks; ++b) {
        BasicBlock* bb = &ws.blocks[b];
        BitSet256 live = bb.live_out;

        int start = bb.first_instr;
        int end = start + bb.instr_count;
        for (int i = end - 1; i >= start; --i) {
            const Instr* ins = &ws.instrs[i];
            if (ins.dead || ins.op == OP_NOP) continue;

            if (ins.op == OP_MOV && ins.dst != NO_REG && ins.src0 != NO_REG && ins.dst != ins.src0) {
                // Move instruction: remove src0 from live before adding dst interferences
                // so that src0 and dst can be coalesced unless they interfere elsewhere!
                live.reset(ins.src0);

                if (ws.num_moves < MAX_MOVES) {
                    int mid = ws.num_moves++;
                    ws.moves[mid].dst = ins.dst;
                    ws.moves[mid].src = ins.src0;
                    ws.moves[mid].state = MOVE_WORKLIST;
                    addMoveLink(ws, ins.dst, mid);
                    addMoveLink(ws, ins.src0, mid);
                    ws.worklist_moves[ws.wl_moves_top++] = mid;
                }

                live.set(ins.dst);
                addDefInterferences(ws, ins.dst, live);
                live.reset(ins.dst);
                live.set(ins.src0);
            } else {
                // Non-move instruction
                if (ins.dst != NO_REG) {
                    live.set(ins.dst);
                    addDefInterferences(ws, ins.dst, live);
                }

                // OP_CALL clobbers caller-saved registers -> interfere with all live regs across call
                if (ins.op == OP_CALL) {
                    for (int cs = 0; cs < ws.num_caller_saved; ++cs) {
                        addDefInterferences(ws, cs, live);
                    }
                    for (int cs = 0; cs < ws.num_caller_saved; ++cs) {
                        live.reset(cs);
                    }
                }

                if (ins.dst != NO_REG) {
                    live.reset(ins.dst);
                }
                if (ins.src0 != NO_REG) {
                    live.set(ins.src0);
                }
                if (ins.src1 != NO_REG) {
                    live.set(ins.src1);
                }
            }
        }
    }
}
