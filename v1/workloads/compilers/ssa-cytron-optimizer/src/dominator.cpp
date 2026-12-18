#include "dominator.hpp"

namespace ssa {

namespace {

struct LtState {
    const Function &fn;
    uint32_t n;
    uint32_t timer = 0;

    /* 1-based DFS numbering (0 = unvisited) */
    Vec<uint32_t> dfn;
    Vec<uint32_t> vertex;   /* 1..timer -> block id */
    Vec<uint32_t> parent;   /* block id -> DFS parent block id */
    Vec<uint32_t> semi;     /* block id -> semidominator DFS number */
    Vec<uint32_t> ancestor; /* union-find forest parent (block id, UINT32_MAX = root) */
    Vec<uint32_t> label;    /* best min-semi vertex on path to forest root */
    Vec<Vec<uint32_t>> bucket;

    LtState(const Function &f) : fn(f), n(f.blocks.size()) {
        dfn.assign(n, 0);
        vertex.assign(n + 1, 0);
        parent.assign(n, UINT32_MAX);
        semi.assign(n, 0);
        ancestor.assign(n, UINT32_MAX);
        label.assign(n, 0);
        bucket.resize(n);
        for (uint32_t i = 0; i < n; i++) label[i] = i;
    }

    void dfs(uint32_t v) {
        dfn[v] = ++timer;
        vertex[timer] = v;
        semi[v] = timer;
        for (uint32_t w : fn.blocks[v].succs) {
            if (dfn[w] == 0) {
                parent[w] = v;
                dfs(w);
            }
        }
    }

    void compress(uint32_t v) {
        uint32_t a = ancestor[v];
        if (a != UINT32_MAX && ancestor[a] != UINT32_MAX) {
            compress(a);
            if (semi[label[a]] < semi[label[v]]) {
                label[v] = label[a];
            }
            ancestor[v] = ancestor[a];
        }
    }

    uint32_t eval(uint32_t v) {
        if (ancestor[v] == UINT32_MAX) return v;
        compress(v);
        return label[v];
    }

    void link(uint32_t v, uint32_t w) {
        ancestor[w] = v;
    }
};

void euler_dfs(uint32_t u, DomInfo &di, uint32_t &clk) {
    di.tin[u] = ++clk;
    for (uint32_t c : di.dom_tree[u]) {
        euler_dfs(c, di, clk);
    }
    di.tout[u] = clk;
}

} // namespace

DomInfo compute_dominators_and_frontiers(const Function &fn) {
    DomInfo di;
    uint32_t n = fn.blocks.size();
    di.nblocks = n;
    di.idom.assign(n, -1);
    di.dom_tree.resize(n);
    di.df.resize(n);
    di.tin.assign(n, 0);
    di.tout.assign(n, 0);
    di.reachable.assign(n, false);
    if (n == 0) return di;

    LtState st(fn);
    st.dfs(0);

    for (uint32_t i = 1; i <= st.timer; i++) {
        uint32_t b = st.vertex[i];
        di.reachable[b] = true;
        di.rpo.push(b);
    }

    /* Step 2 & 3: Compute semidominators and implicit idoms in reverse DFS order */
    for (uint32_t i = st.timer; i >= 2; i--) {
        uint32_t w = st.vertex[i];
        for (uint32_t v : fn.blocks[w].preds) {
            if (st.dfn[v] == 0) continue; /* ignore unreachable preds */
            uint32_t u = st.eval(v);
            if (st.semi[u] < st.semi[w]) {
                st.semi[w] = st.semi[u];
            }
        }
        st.bucket[st.vertex[st.semi[w]]].push(w);
        uint32_t pw = st.parent[w];
        st.link(pw, w);

        auto &bkt = st.bucket[pw];
        for (uint32_t j = 0; j < bkt.size(); j++) {
            uint32_t v = bkt[j];
            uint32_t u = st.eval(v);
            di.idom[v] = (st.semi[u] < st.semi[v]) ? static_cast<int32_t>(u)
                                                   : static_cast<int32_t>(pw);
        }
        bkt.clear();
    }

    /* Step 4: Explicit idom adjustment in forward DFS order */
    for (uint32_t i = 2; i <= st.timer; i++) {
        uint32_t w = st.vertex[i];
        if (di.idom[w] != static_cast<int32_t>(st.vertex[st.semi[w]])) {
            di.idom[w] = di.idom[di.idom[w]];
        }
    }
    di.idom[0] = -1;

    /* Build dominator tree children and Euler-tour timestamps */
    for (uint32_t i = 2; i <= st.timer; i++) {
        uint32_t w = st.vertex[i];
        if (di.idom[w] >= 0) {
            di.dom_tree[di.idom[w]].push(w);
        }
    }
    uint32_t clk = 0;
    euler_dfs(0, di, clk);

    /* Cytron et al. Dominance Frontier algorithm */
    for (uint32_t i = 1; i <= st.timer; i++) {
        uint32_t b = st.vertex[i];
        /* Count reachable predecessors */
        uint32_t rpreds = 0;
        for (uint32_t p : fn.blocks[b].preds) {
            if (di.reachable[p]) rpreds++;
        }
        if (rpreds >= 2) {
            for (uint32_t p : fn.blocks[b].preds) {
                if (!di.reachable[p]) continue;
                int32_t runner = static_cast<int32_t>(p);
                while (runner != -1 && runner != di.idom[b]) {
                    di.df[runner].push_unique(b);
                    runner = di.idom[runner];
                }
            }
        }
    }

    return di;
}

} // namespace ssa
