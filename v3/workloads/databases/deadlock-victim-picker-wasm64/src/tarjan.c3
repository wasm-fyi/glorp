module tarjan;

const usz MAX_TX = 64;

struct WaitForGraph {
    ulong[MAX_TX] wait_mask;
    bool[MAX_TX] active;
    uint[MAX_TX] undo_bytes;
    uint[MAX_TX] locks_held;
    uint[MAX_TX] start_ts;
    usz num_tx;
}

struct SccResult {
    int[MAX_TX] scc_id;
    uint[MAX_TX] scc_size;
    bool[MAX_TX] scc_is_cycle;
    uint scc_count;
    uint cyclic_scc_count;
}

struct TarjanState {
    int[MAX_TX] index;
    int[MAX_TX] lowlink;
    bool[MAX_TX] on_stack;
    usz[MAX_TX] stack;
    usz sp;
    int next_index;
}

fn void strongconnect(WaitForGraph* g, TarjanState* ts, SccResult* res, usz v) {
    ts.index[v] = ts.next_index;
    ts.lowlink[v] = ts.next_index;
    ts.next_index++;
    ts.stack[ts.sp++] = v;
    ts.on_stack[v] = true;

    ulong edges = g.wait_mask[v];
    for (usz w = 0; w < g.num_tx; w++) {
        if ((edges & (1UL << w)) == 0 || !g.active[w]) continue;

        if (ts.index[w] < 0) {
            strongconnect(g, ts, res, w);
            if (ts.lowlink[w] < ts.lowlink[v]) {
                ts.lowlink[v] = ts.lowlink[w];
            }
        } else if (ts.on_stack[w]) {
            if (ts.index[w] < ts.lowlink[v]) {
                ts.lowlink[v] = ts.index[w];
            }
        }
    }

    if (ts.lowlink[v] == ts.index[v]) {
        int sid = (int)res.scc_count;
        res.scc_count++;
        uint comp_size = 0;
        bool has_self_loop = false;

        while (true) {
            usz w = ts.stack[--ts.sp];
            ts.on_stack[w] = false;
            res.scc_id[w] = sid;
            comp_size++;
            if ((g.wait_mask[w] & (1UL << w)) != 0) {
                has_self_loop = true;
            }
            if (w == v) break;
        }

        res.scc_size[sid] = comp_size;
        bool is_cyc = (comp_size > 1) || has_self_loop;
        res.scc_is_cycle[sid] = is_cyc;
        if (is_cyc) {
            res.cyclic_scc_count++;
        }
    }
}

fn void find_sccs(WaitForGraph* g, SccResult* res) {
    TarjanState ts;
    ts.sp = 0;
    ts.next_index = 0;
    res.scc_count = 0;
    res.cyclic_scc_count = 0;

    for (usz i = 0; i < MAX_TX; i++) {
        ts.index[i] = -1;
        ts.lowlink[i] = -1;
        ts.on_stack[i] = false;
        res.scc_id[i] = -1;
        res.scc_size[i] = 0;
        res.scc_is_cycle[i] = false;
    }

    for (usz v = 0; v < g.num_tx; v++) {
        if (g.active[v] && ts.index[v] < 0) {
            strongconnect(g, &ts, res, v);
        }
    }
}
