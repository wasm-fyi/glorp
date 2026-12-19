module bk;
import types;

fn void mark_active(BKGraph* g, int v) @inline {
    if (!g.in_active[v]) {
        g.in_active[v] = true;
        g.active_q[g.active_tail] = v;
        g.active_tail = (g.active_tail + 1) & types::ACTIVE_Q_MASK;
        g.active_count++;
    }
}

fn int pop_active(BKGraph* g) @inline {
    while (g.active_count > 0) {
        int v = g.active_q[g.active_head];
        g.active_head = (g.active_head + 1) & types::ACTIVE_Q_MASK;
        g.active_count--;
        g.in_active[v] = false;
        if (g.tree[v] != types::TREE_FREE) {
            return v;
        }
    }
    return -1;
}

fn int peek_active(BKGraph* g) @inline {
    while (g.active_count > 0) {
        int v = g.active_q[g.active_head];
        if (g.tree[v] != types::TREE_FREE) {
            return v;
        }
        g.active_head = (g.active_head + 1) & types::ACTIVE_Q_MASK;
        g.active_count--;
        g.in_active[v] = false;
    }
    return -1;
}

fn void push_orphan(BKGraph* g, int v) @inline {
    g.parent_edge[v] = types::PARENT_ORPHAN;
    if (g.orphan_tail < types::ORPHAN_Q_CAP) {
        g.orphan_q[g.orphan_tail++] = v;
    }
    g.orphan_count++;
}

// Growth stage: expands active nodes until an S-T bridge edge (pointing S -> T) is found, or returns -1.
fn int grow_trees(BKGraph* g) {
    while (true) {
        int u = peek_active(g);
        if (u < 0) return -1;

        char utree = g.tree[u];
        int e = g.head[u];
        while (e >= 0) {
            g.growth_scans++;
            // Residual capacity in direction of search tree growth:
            // TREE_S expands forward along (u -> v): rcap[e]
            // TREE_T expands backward along (v -> u): rcap[e^1]
            int cap = (utree == types::TREE_S) ? g.edges[e].rcap : g.edges[e ^ 1].rcap;
            if (cap > 0) {
                int v = g.edges[e].to;
                char vtree = g.tree[v];
                if (vtree == types::TREE_FREE) {
                    g.tree[v] = utree;
                    g.parent_edge[v] = e ^ 1; // points from v back to u
                    g.timestamp[v] = g.timestamp[u];
                    g.dist[v] = g.dist[u] + 1;
                    mark_active(g, v);
                } else if (vtree != utree) {
                    // Found augmenting path! Return oriented bridge edge (S -> T)
                    return (utree == types::TREE_S) ? e : (e ^ 1);
                }
            }
            e = g.edges[e].next;
        }

        // All neighbors of u scanned without collision; deactivate u
        pop_active(g);
    }
}

// Augment stage: push bottleneck flow along S-path + bridge_e + T-path, queuing saturated children as orphans.
fn void augment(BKGraph* g, int bridge_e) {
    g.augment_count++;
    int s_start = g.edges[bridge_e ^ 1].to;
    int t_start = g.edges[bridge_e].to;

    int bottleneck = g.edges[bridge_e].rcap;

    // 1a. Find bottleneck in S-tree (walking backward via parent_edge)
    int cur = s_start;
    while (true) {
        int pe = g.parent_edge[cur];
        if (pe == types::PARENT_TERMINAL) break;
        // pe points cur -> parent; forward edge is pe^1 (parent -> cur)
        int c = g.edges[pe ^ 1].rcap;
        if (c < bottleneck) bottleneck = c;
        cur = g.edges[pe].to;
    }
    if (g.tr_cap[cur] < bottleneck) bottleneck = g.tr_cap[cur];

    // 1b. Find bottleneck in T-tree (walking forward via parent_edge)
    cur = t_start;
    while (true) {
        int pe = g.parent_edge[cur];
        if (pe == types::PARENT_TERMINAL) break;
        int c = g.edges[pe].rcap;
        if (c < bottleneck) bottleneck = c;
        cur = g.edges[pe].to;
    }
    if (-g.tr_cap[cur] < bottleneck) bottleneck = -g.tr_cap[cur];

    // 2. Push bottleneck along bridge
    g.edges[bridge_e].rcap -= bottleneck;
    g.edges[bridge_e ^ 1].rcap += bottleneck;
    g.total_flow += (long)bottleneck;

    // 3a. Update S-tree path & collect orphans
    cur = s_start;
    while (true) {
        int pe = g.parent_edge[cur];
        if (pe == types::PARENT_TERMINAL) break;
        int fwd = pe ^ 1;
        g.edges[fwd].rcap -= bottleneck;
        g.edges[pe].rcap += bottleneck;
        if (g.edges[fwd].rcap == 0) {
            push_orphan(g, cur);
        }
        cur = g.edges[pe].to;
    }
    g.tr_cap[cur] -= bottleneck;
    if (g.tr_cap[cur] == 0) {
        push_orphan(g, cur);
    }

    // 3b. Update T-tree path & collect orphans
    cur = t_start;
    while (true) {
        int pe = g.parent_edge[cur];
        if (pe == types::PARENT_TERMINAL) break;
        g.edges[pe].rcap -= bottleneck;
        g.edges[pe ^ 1].rcap += bottleneck;
        if (g.edges[pe].rcap == 0) {
            push_orphan(g, cur);
        }
        cur = g.edges[pe].to;
    }
    g.tr_cap[cur] += bottleneck;
    if (g.tr_cap[cur] == 0) {
        push_orphan(g, cur);
    }
}

// Check whether `v` has a valid unbroken ancestor chain to terminal S/T, caching distance with global_time.
fn int check_origin_dist(BKGraph* g, int v_start) {
    int cur = v_start;
    int steps = 0;
    while (true) {
        if (g.timestamp[cur] == g.global_time) {
            return g.dist[cur] + steps;
        }
        int pe = g.parent_edge[cur];
        if (pe == types::PARENT_TERMINAL) {
            g.timestamp[cur] = g.global_time;
            g.dist[cur] = 1;
            return 1 + steps;
        }
        if (pe == types::PARENT_ORPHAN || pe == types::PARENT_NONE) {
            return -1;
        }
        cur = g.edges[pe].to;
        steps++;
    }
}

// Adoption stage: re-parent orphans to valid same-tree neighbors or disband into FREE.
fn void adopt_orphans(BKGraph* g) {
    while (g.orphan_head < g.orphan_tail) {
        int u = g.orphan_q[g.orphan_head++];
        char utree = g.tree[u];
        if (utree == types::TREE_FREE) continue;

        int best_e = types::PARENT_NONE;
        int best_d = 0x3FFFFFFF;

        int e = g.head[u];
        while (e >= 0) {
            int v = g.edges[e].to;
            if (g.tree[v] == utree) {
                int cap = (utree == types::TREE_S) ? g.edges[e ^ 1].rcap : g.edges[e].rcap;
                if (cap > 0) {
                    int d = check_origin_dist(g, v);
                    if (d > 0 && d < best_d) {
                        best_d = d;
                        best_e = e;
                    }
                }
            }
            e = g.edges[e].next;
        }

        if (best_e != types::PARENT_NONE) {
            g.parent_edge[u] = best_e;
            g.timestamp[u] = g.global_time;
            g.dist[u] = best_d + 1;
            g.adoption_relocations++;
        } else {
            // No valid parent found: scan same-tree neighbors before freeing u
            e = g.head[u];
            while (e >= 0) {
                int v = g.edges[e].to;
                if (g.tree[v] == utree) {
                    int cap = (utree == types::TREE_S) ? g.edges[e ^ 1].rcap : g.edges[e].rcap;
                    if (cap > 0) {
                        mark_active(g, v);
                    }
                    int vpe = g.parent_edge[v];
                    if (vpe >= 0 && g.edges[vpe].to == u) {
                        push_orphan(g, v);
                    }
                }
                e = g.edges[e].next;
            }
            g.tree[u] = types::TREE_FREE;
            g.parent_edge[u] = types::PARENT_NONE;
        }
    }
    g.orphan_head = 0;
    g.orphan_tail = 0;
}

fn long solve_boykov_kolmogorov(BKGraph* g) {
    g.active_head = 0;
    g.active_tail = 0;
    g.active_count = 0;
    g.orphan_head = 0;
    g.orphan_tail = 0;
    g.global_time = 1;

    for (int i = 0; i < g.num_nodes; i++) {
        g.in_active[i] = false;
        g.timestamp[i] = 0;
        if (g.tr_cap[i] > 0) {
            g.tree[i] = types::TREE_S;
            g.parent_edge[i] = types::PARENT_TERMINAL;
            g.dist[i] = 1;
            mark_active(g, i);
        } else if (g.tr_cap[i] < 0) {
            g.tree[i] = types::TREE_T;
            g.parent_edge[i] = types::PARENT_TERMINAL;
            g.dist[i] = 1;
            mark_active(g, i);
        } else {
            g.tree[i] = types::TREE_FREE;
            g.parent_edge[i] = types::PARENT_NONE;
            g.dist[i] = 0;
        }
    }

    while (true) {
        int bridge_e = grow_trees(g);
        if (bridge_e < 0) break;

        g.global_time++;
        augment(g, bridge_e);
        adopt_orphans(g);
    }

    return g.total_flow;
}

// Compute exact S-T cut capacity on original edge weights to verify max-flow == min-cut theorem
fn long compute_verified_cut_capacity(BKGraph* g, int* out_s_count) {
    long cut = 0;
    int sc = 0;
    for (int u = 0; u < g.num_nodes; u++) {
        bool u_in_s = (g.tree[u] == types::TREE_S);
        if (u_in_s) {
            sc++;
            cut += (long)g.orig_cap_t[u];
            int e = g.head[u];
            while (e >= 0) {
                int v = g.edges[e].to;
                if (g.tree[v] != types::TREE_S) {
                    cut += (long)g.edges[e].orig_cap;
                }
                e = g.edges[e].next;
            }
        } else {
            cut += (long)g.orig_cap_s[u];
        }
    }
    *out_s_count = sc;
    return cut;
}
