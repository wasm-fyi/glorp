module hld;

import tree;
import segtree;

struct HldState {
    int n;
    int[tree::MAX_N] parent;
    int[tree::MAX_N] depth;
    int[tree::MAX_N] sub_size;
    int[tree::MAX_N] heavy;
    int[tree::MAX_N] chain_head;
    int[tree::MAX_N] pos;
    int[tree::MAX_N] inv_pos;
    int[tree::MAX_N] bfs_order;
    int[tree::MAX_N] dfs_stack;
    int[tree::MAX_N] dfs_head;
}

HldState g_hld;

fn void hld_build(int root) {
    int n = tree::g_tree.n;
    g_hld.n = n;
    for (int i = 0; i < n; i++) {
        g_hld.parent[i] = -1;
        g_hld.depth[i] = 0;
        g_hld.sub_size[i] = 1;
        g_hld.heavy[i] = -1;
    }

    // Pass 1: Iterative BFS ordering so reverse order computes subtree sizes & heavy children
    int qh = 0;
    int qt = 0;
    g_hld.bfs_order[qt++] = root;
    while (qh < qt) {
        int u = g_hld.bfs_order[qh++];
        int p = g_hld.parent[u];
        for (int e = tree::g_tree.head[u]; e != -1; e = tree::g_tree.nxt[e]) {
            int v = tree::g_tree.to[e];
            if (v != p) {
                g_hld.parent[v] = u;
                g_hld.depth[v] = g_hld.depth[u] + 1;
                g_hld.bfs_order[qt++] = v;
            }
        }
    }

    for (int idx = qt - 1; idx >= 0; idx--) {
        int u = g_hld.bfs_order[idx];
        int p = g_hld.parent[u];
        if (p != -1) {
            g_hld.sub_size[p] += g_hld.sub_size[u];
            int cur_h = g_hld.heavy[p];
            if (cur_h == -1 || g_hld.sub_size[u] > g_hld.sub_size[cur_h]) {
                g_hld.heavy[p] = u;
            }
        }
    }

    // Pass 2: Iterative DFS assigning heavy chains first so each chain is contiguous in pos[]
    int sp = 0;
    int timer = 0;
    g_hld.dfs_stack[sp] = root;
    g_hld.dfs_head[sp] = root;
    sp++;

    while (sp > 0) {
        sp--;
        int u = g_hld.dfs_stack[sp];
        int ch = g_hld.dfs_head[sp];

        g_hld.chain_head[u] = ch;
        g_hld.pos[u] = timer;
        g_hld.inv_pos[timer] = u;
        segtree::base_arr[timer] = tree::g_tree.init_val[u];
        timer++;

        int hv = g_hld.heavy[u];
        int p = g_hld.parent[u];

        // Push light children first so heavy child sits on top of stack and is popped next
        for (int e = tree::g_tree.head[u]; e != -1; e = tree::g_tree.nxt[e]) {
            int v = tree::g_tree.to[e];
            if (v != p && v != hv) {
                g_hld.dfs_stack[sp] = v;
                g_hld.dfs_head[sp] = v;
                sp++;
            }
        }
        if (hv != -1) {
            g_hld.dfs_stack[sp] = hv;
            g_hld.dfs_head[sp] = ch;
            sp++;
        }
    }

    segtree::seg_build(1, 0, n - 1);
}

fn int hld_lca(int u, int v) {
    while (g_hld.chain_head[u] != g_hld.chain_head[v]) {
        if (g_hld.depth[g_hld.chain_head[u]] < g_hld.depth[g_hld.chain_head[v]]) {
            int tmp = u;
            u = v;
            v = tmp;
        }
        u = g_hld.parent[g_hld.chain_head[u]];
    }
    return g_hld.depth[u] < g_hld.depth[v] ? u : v;
}

fn void hld_path_add(int u, int v, long delta) {
    int n = g_hld.n;
    while (g_hld.chain_head[u] != g_hld.chain_head[v]) {
        if (g_hld.depth[g_hld.chain_head[u]] < g_hld.depth[g_hld.chain_head[v]]) {
            int tmp = u;
            u = v;
            v = tmp;
        }
        int ch = g_hld.chain_head[u];
        segtree::seg_range_add(1, 0, n - 1, g_hld.pos[ch], g_hld.pos[u], delta);
        u = g_hld.parent[ch];
    }
    if (g_hld.depth[u] > g_hld.depth[v]) {
        int tmp = u;
        u = v;
        v = tmp;
    }
    segtree::seg_range_add(1, 0, n - 1, g_hld.pos[u], g_hld.pos[v], delta);
}

fn long hld_path_sum(int u, int v) {
    int n = g_hld.n;
    long ans = 0;
    while (g_hld.chain_head[u] != g_hld.chain_head[v]) {
        if (g_hld.depth[g_hld.chain_head[u]] < g_hld.depth[g_hld.chain_head[v]]) {
            int tmp = u;
            u = v;
            v = tmp;
        }
        int ch = g_hld.chain_head[u];
        ans += segtree::seg_query_sum(1, 0, n - 1, g_hld.pos[ch], g_hld.pos[u]);
        u = g_hld.parent[ch];
    }
    if (g_hld.depth[u] > g_hld.depth[v]) {
        int tmp = u;
        u = v;
        v = tmp;
    }
    ans += segtree::seg_query_sum(1, 0, n - 1, g_hld.pos[u], g_hld.pos[v]);
    return ans;
}

fn long hld_path_max(int u, int v) {
    int n = g_hld.n;
    long ans = segtree::NEG_INF;
    while (g_hld.chain_head[u] != g_hld.chain_head[v]) {
        if (g_hld.depth[g_hld.chain_head[u]] < g_hld.depth[g_hld.chain_head[v]]) {
            int tmp = u;
            u = v;
            v = tmp;
        }
        int ch = g_hld.chain_head[u];
        long cm = segtree::seg_query_max(1, 0, n - 1, g_hld.pos[ch], g_hld.pos[u]);
        if (cm > ans) ans = cm;
        u = g_hld.parent[ch];
    }
    if (g_hld.depth[u] > g_hld.depth[v]) {
        int tmp = u;
        u = v;
        v = tmp;
    }
    long last_m = segtree::seg_query_max(1, 0, n - 1, g_hld.pos[u], g_hld.pos[v]);
    if (last_m > ans) ans = last_m;
    return ans;
}
