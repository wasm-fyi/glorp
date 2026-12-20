module irc_allocator;

import core.simd;
import ir_types;
import interference;

@nogc nothrow:

pragma(inline, true)
int getAlias(RegAllocWorkspace* ws, int n) {
    while (ws.node_state[n] == NODE_COALESCED) {
        n = ws.alias_of[n];
    }
    return n;
}

pragma(inline, true)
bool isActiveNode(const RegAllocWorkspace* ws, int n) {
    ubyte st = ws.node_state[n];
    return st != NODE_ON_STACK && st != NODE_COALESCED;
}

bool moveRelated(const RegAllocWorkspace* ws, int n) {
    int p = ws.move_head[n];
    while (p != -1) {
        int mid = ws.move_pool[p].move_id;
        ubyte ms = ws.moves[mid].state;
        if (ms == MOVE_ACTIVE || ms == MOVE_WORKLIST) {
            return true;
        }
        p = ws.move_pool[p].next;
    }
    return false;
}

void enableMovesForNode(RegAllocWorkspace* ws, int n) {
    int p = ws.move_head[n];
    while (p != -1) {
        int mid = ws.move_pool[p].move_id;
        if (ws.moves[mid].state == MOVE_ACTIVE) {
            ws.moves[mid].state = MOVE_WORKLIST;
            if (ws.wl_moves_top < MAX_MOVES) {
                ws.worklist_moves[ws.wl_moves_top++] = mid;
            }
        }
        p = ws.move_pool[p].next;
    }
}

void enableMoves(RegAllocWorkspace* ws, int n) {
    enableMovesForNode(ws, n);
    int p = ws.adj_head[n];
    while (p != -1) {
        int m = ws.adj_pool[p].node;
        if (isActiveNode(ws, m)) {
            enableMovesForNode(ws, m);
        }
        p = ws.adj_pool[p].next;
    }
}

void decrementDegree(RegAllocWorkspace* ws, int m) {
    if (m < ws.num_pregs) return;
    int d = ws.degree[m];
    ws.degree[m] = d - 1;
    if (d == ws.num_pregs) {
        enableMoves(ws, m);
        if (ws.node_state[m] == NODE_SPILL) {
            if (moveRelated(ws, m)) {
                ws.node_state[m] = NODE_FREEZE;
                ws.freeze_wl[ws.freeze_top++] = m;
            } else {
                ws.node_state[m] = NODE_SIMPLIFY;
                ws.simplify_wl[ws.simplify_top++] = m;
            }
        }
    }
}

void makeWorklist(RegAllocWorkspace* ws) {
    ws.simplify_top = 0;
    ws.freeze_top = 0;
    ws.spill_top = 0;
    ws.spilled_top = 0;
    ws.coalesced_top = 0;
    ws.stack_top = 0;

    int K = ws.num_pregs;
    for (int n = K; n < ws.num_regs; ++n) {
        if (ws.degree[n] >= K) {
            ws.node_state[n] = NODE_SPILL;
            ws.spill_wl[ws.spill_top++] = n;
        } else if (moveRelated(ws, n)) {
            ws.node_state[n] = NODE_FREEZE;
            ws.freeze_wl[ws.freeze_top++] = n;
        } else {
            ws.node_state[n] = NODE_SIMPLIFY;
            ws.simplify_wl[ws.simplify_top++] = n;
        }
    }
}

bool simplifyStep(RegAllocWorkspace* ws) {
    while (ws.simplify_top > 0) {
        int n = ws.simplify_wl[--ws.simplify_top];
        if (ws.node_state[n] != NODE_SIMPLIFY) continue;

        ws.node_state[n] = NODE_ON_STACK;
        ws.select_stack[ws.stack_top++] = n;
        ws.stats.simplified_nodes++;

        int p = ws.adj_head[n];
        while (p != -1) {
            int m = ws.adj_pool[p].node;
            if (isActiveNode(ws, m)) {
                decrementDegree(ws, m);
            }
            p = ws.adj_pool[p].next;
        }
        return true;
    }
    return false;
}

/// George's conservative coalescing criterion for coalescing `v` into precolored `u`:
/// Every active neighbor `t` of `v` either already interferes with `u`, is precolored,
/// or has degree < K.
bool georgeOK(const RegAllocWorkspace* ws, int u, int v) {
    int K = ws.num_pregs;
    int p = ws.adj_head[v];
    while (p != -1) {
        int t = ws.adj_pool[p].node;
        if (isActiveNode(ws, t)) {
            if (!(ws.degree[t] < K || t < K || hasEdge(ws, t, u))) {
                return false;
            }
        }
        p = ws.adj_pool[p].next;
    }
    return true;
}

/// Briggs's conservative coalescing criterion for two non-precolored nodes `u`, `v`:
/// Uses SIMD128 bitmatrix OR to form union of neighborhoods `adj(u) | adj(v)` in 2 instructions,
/// and counts active neighbors with degree >= K; safe iff count < K.
bool briggsConservative(const RegAllocWorkspace* ws, int u, int v) {
    BitSet256 uni = ws.adj_bitmat[u];
    uni.orWith(ws.adj_bitmat[v]);
    uni.reset(u);
    uni.reset(v);

    int K = ws.num_pregs;
    int high_deg = 0;
    const(uint)* words = cast(const(uint)*)&uni.v[0];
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
            int t = (w << 5) + bit_pos;
            if (isActiveNode(ws, t) && ws.degree[t] >= K) {
                high_deg++;
                if (high_deg >= K) return false;
            }
            bits ^= lsb;
        }
    }
    return true;
}

void addWorkList(RegAllocWorkspace* ws, int u) {
    if (u >= ws.num_pregs && !moveRelated(ws, u) && ws.degree[u] < ws.num_pregs) {
        if (ws.node_state[u] == NODE_FREEZE) {
            ws.node_state[u] = NODE_SIMPLIFY;
            ws.simplify_wl[ws.simplify_top++] = u;
        }
    }
}

void combineNodes(RegAllocWorkspace* ws, int u, int v) {
    ws.node_state[v] = NODE_COALESCED;
    ws.coalesced_nodes[ws.coalesced_top++] = v;
    ws.alias_of[v] = u;

    // Combine spill costs so coalesced node reflects full traffic
    if (u >= ws.num_pregs) {
        ws.spill_cost[u] += ws.spill_cost[v];
        if (ws.is_spill_temp[v] != 0) ws.is_spill_temp[u] = 1;
    }

    // Merge move list of v into u
    int mp = ws.move_head[v];
    while (mp != -1) {
        int mid = ws.move_pool[mp].move_id;
        addMoveLink(ws, u, mid);
        mp = ws.move_pool[mp].next;
    }
    enableMovesForNode(ws, v);

    // Transfer active interferences of v to u
    int p = ws.adj_head[v];
    while (p != -1) {
        int t = ws.adj_pool[p].node;
        if (isActiveNode(ws, t)) {
            addEdge(ws, t, u);
            decrementDegree(ws, t);
        }
        p = ws.adj_pool[p].next;
    }

    if (u >= ws.num_pregs && ws.degree[u] >= ws.num_pregs && ws.node_state[u] == NODE_FREEZE) {
        ws.node_state[u] = NODE_SPILL;
        ws.spill_wl[ws.spill_top++] = u;
    }
}

bool coalesceStep(RegAllocWorkspace* ws) {
    while (ws.wl_moves_top > 0) {
        int mid = ws.worklist_moves[--ws.wl_moves_top];
        if (ws.moves[mid].state != MOVE_WORKLIST) continue;

        int x = getAlias(ws, ws.moves[mid].dst);
        int y = getAlias(ws, ws.moves[mid].src);
        int u, v;
        if (y < ws.num_pregs) {
            u = y;
            v = x;
        } else {
            u = x;
            v = y;
        }

        if (u == v) {
            ws.moves[mid].state = MOVE_COALESCED;
            ws.stats.coalesced_moves++;
            addWorkList(ws, u);
        } else if (v < ws.num_pregs || hasEdge(ws, u, v)) {
            ws.moves[mid].state = MOVE_CONSTRAINED;
            ws.stats.constrained_moves++;
            addWorkList(ws, u);
            addWorkList(ws, v);
        } else if ((u < ws.num_pregs && georgeOK(ws, u, v)) ||
                   (u >= ws.num_pregs && briggsConservative(ws, u, v))) {
            ws.moves[mid].state = MOVE_COALESCED;
            ws.stats.coalesced_moves++;
            combineNodes(ws, u, v);
            addWorkList(ws, u);
        } else {
            ws.moves[mid].state = MOVE_ACTIVE;
        }
        return true;
    }
    return false;
}

void freezeMoves(RegAllocWorkspace* ws, int u) {
    int p = ws.move_head[u];
    while (p != -1) {
        int mid = ws.move_pool[p].move_id;
        ubyte ms = ws.moves[mid].state;
        if (ms == MOVE_ACTIVE || ms == MOVE_WORKLIST) {
            int x = getAlias(ws, ws.moves[mid].dst);
            int y = getAlias(ws, ws.moves[mid].src);
            int v = (y == getAlias(ws, u)) ? x : y;
            ws.moves[mid].state = MOVE_FROZEN;
            ws.stats.frozen_moves++;

            if (v >= ws.num_pregs && ws.node_state[v] == NODE_FREEZE &&
                !moveRelated(ws, v) && ws.degree[v] < ws.num_pregs) {
                ws.node_state[v] = NODE_SIMPLIFY;
                ws.simplify_wl[ws.simplify_top++] = v;
            }
        }
        p = ws.move_pool[p].next;
    }
}

bool freezeStep(RegAllocWorkspace* ws) {
    while (ws.freeze_top > 0) {
        int u = ws.freeze_wl[--ws.freeze_top];
        if (ws.node_state[u] != NODE_FREEZE) continue;

        ws.node_state[u] = NODE_SIMPLIFY;
        ws.simplify_wl[ws.simplify_top++] = u;
        freezeMoves(ws, u);
        return true;
    }
    return false;
}

/// Chaitin-Briggs heuristic: choose node in spillWorklist with minimum spill_cost / degree
bool selectSpillStep(RegAllocWorkspace* ws) {
    int best_idx = -1;
    int best_node = -1;
    double best_metric = 1.0e30;

    for (int i = 0; i < ws.spill_top; ++i) {
        int m = ws.spill_wl[i];
        if (ws.node_state[m] != NODE_SPILL) continue;
        double deg = (ws.degree[m] > 0) ? cast(double)ws.degree[m] : 1.0;
        double metric = ws.spill_cost[m] / deg;
        if (metric < best_metric) {
            best_metric = metric;
            best_node = m;
            best_idx = i;
        }
    }

    if (best_node < 0) {
        ws.spill_top = 0;
        return false;
    }

    // Remove chosen node from spill_wl
    ws.spill_wl[best_idx] = ws.spill_wl[--ws.spill_top];

    ws.node_state[best_node] = NODE_SIMPLIFY;
    ws.simplify_wl[ws.simplify_top++] = best_node;
    freezeMoves(ws, best_node);
    return true;
}

/// Optimistic coloring phase (Briggs): pop selectStack, assign lowest free physical
/// register not taken by colored/precolored neighbors. Record actual spills if none free.
void assignColors(RegAllocWorkspace* ws) {
    int K = ws.num_pregs;
    uint all_mask = (1u << K) - 1u;

    while (ws.stack_top > 0) {
        int n = ws.select_stack[--ws.stack_top];
        uint used_mask = 0u;

        int p = ws.adj_head[n];
        while (p != -1) {
            int w = getAlias(ws, ws.adj_pool[p].node);
            ubyte st = ws.node_state[w];
            if (st == NODE_COLORED || st == NODE_PRECOLORED) {
                int c = ws.color[w];
                if (c >= 0 && c < K) {
                    used_mask |= (1u << c);
                }
            }
            p = ws.adj_pool[p].next;
        }

        uint avail = all_mask & (~used_mask);
        if (avail == 0u) {
            ws.node_state[n] = NODE_SPILLED;
            ws.spilled_nodes[ws.spilled_top++] = n;
        } else {
            // Prefer callee-saved registers (>= num_caller_saved) if node has high cost,
            // otherwise lowest available physical register
            int chosen = -1;
            if (ws.spill_cost[n] >= 4.0) {
                for (int r = ws.num_caller_saved; r < K; ++r) {
                    if ((avail & (1u << r)) != 0u) {
                        chosen = r;
                        break;
                    }
                }
            }
            if (chosen < 0) {
                for (int r = 0; r < K; ++r) {
                    if ((avail & (1u << r)) != 0u) {
                        chosen = r;
                        break;
                    }
                }
            }
            ws.node_state[n] = NODE_COLORED;
            ws.color[n] = chosen;
        }
    }

    // Assign colors to all coalesced nodes from their representative alias
    for (int i = 0; i < ws.coalesced_top; ++i) {
        int n = ws.coalesced_nodes[i];
        int a = getAlias(ws, n);
        ws.color[n] = ws.color[a];
    }
}

/// Run one full George-Appel IRC pass (MakeWorklist -> Simplify/Coalesce/Freeze/Spill -> AssignColors)
void runIrcPass(RegAllocWorkspace* ws) {
    makeWorklist(ws);

    while (true) {
        if (simplifyStep(ws)) continue;
        if (coalesceStep(ws)) continue;
        if (freezeStep(ws)) continue;
        if (selectSpillStep(ws)) continue;
        break;
    }

    assignColors(ws);
}
