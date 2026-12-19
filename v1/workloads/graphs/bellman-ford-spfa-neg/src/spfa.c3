module spfa;
import graph;

const int DQ_CAP = 1024;
const int DQ_MASK = 1023;

struct SpfaResult {
    bool has_neg_cycle;
    int cycle_len;
    long cycle_weight;
    ulong relaxations;
    ulong lll_rotations;
    ulong slf_front_pushes;
    int[graph::MAX_V] cycle_verts;
    long[graph::MAX_V] dist;
    int[graph::MAX_V] parent;
    long[graph::MAX_V] parent_w;
}

struct Deque {
    int[DQ_CAP] buf;
    int head;
    int tail;
    int count;
    long sum_dist;
}

fn void dq_init(Deque* dq) {
    dq.head = 0;
    dq.tail = 0;
    dq.count = 0;
    dq.sum_dist = 0;
}

fn void dq_push_back(Deque* dq, int v, long d) @inline {
    dq.buf[dq.tail] = v;
    dq.tail = (dq.tail + 1) & DQ_MASK;
    dq.count++;
    dq.sum_dist += d;
}

fn void dq_push_front(Deque* dq, int v, long d) @inline {
    dq.head = (dq.head - 1) & DQ_MASK;
    dq.buf[dq.head] = v;
    dq.count++;
    dq.sum_dist += d;
}

fn int dq_pop_front(Deque* dq, long* dist_arr) @inline {
    int v = dq.buf[dq.head];
    dq.head = (dq.head + 1) & DQ_MASK;
    dq.count--;
    dq.sum_dist -= dist_arr[v];
    return v;
}

fn int dq_front(Deque* dq) @inline {
    return dq.buf[dq.head];
}

fn void run_spfa_slf_lll(Graph* g, int src, SpfaResult* res) {
    int n = g.n;
    bool[graph::MAX_V] in_q;
    int[graph::MAX_V] visits;

    for (int i = 0; i < n; i++) {
        res.dist[i] = graph::INF_DIST;
        res.parent[i] = -1;
        res.parent_w[i] = 0;
        in_q[i] = false;
        visits[i] = 0;
    }

    res.has_neg_cycle = false;
    res.cycle_len = 0;
    res.cycle_weight = 0;
    res.relaxations = 0;
    res.lll_rotations = 0;
    res.slf_front_pushes = 0;

    Deque dq;
    dq_init(&dq);

    res.dist[src] = 0;
    dq_push_back(&dq, src, 0);
    in_q[src] = true;
    visits[src] = 1;

    int neg_seed = -1;

    while (dq.count > 0) {
        // LLL (Large-Label-Last): rotate front vertices whose distance exceeds average queue distance
        int rot = 0;
        while (dq.count > 1 && rot < dq.count) {
            int f = dq_front(&dq);
            if (res.dist[f] * (long)dq.count > dq.sum_dist) {
                dq_pop_front(&dq, &res.dist[0]);
                dq_push_back(&dq, f, res.dist[f]);
                res.lll_rotations++;
                rot++;
            } else {
                break;
            }
        }

        int u = dq_pop_front(&dq, &res.dist[0]);
        in_q[u] = false;
        long du = res.dist[u];

        int e_start = g.head[u];
        int e_end = g.head[u + 1];
        for (int e = e_start; e < e_end; e++) {
            int v = g.to[e];
            long w = g.weight[e];
            long nd = du + w;
            if (nd < res.dist[v]) {
                long old_d = res.dist[v];
                res.dist[v] = nd;
                res.parent[v] = u;
                res.parent_w[v] = w;
                res.relaxations++;

                if (in_q[v]) {
                    dq.sum_dist += (nd - old_d);
                } else {
                    visits[v]++;
                    if (visits[v] >= n) {
                        neg_seed = v;
                        break;
                    }
                    // SLF (Small-Label-First)
                    if (dq.count > 0 && nd < res.dist[dq_front(&dq)]) {
                        dq_push_front(&dq, v, nd);
                        res.slf_front_pushes++;
                    } else {
                        dq_push_back(&dq, v, nd);
                    }
                    in_q[v] = true;
                }
            }
        }

        if (neg_seed >= 0) break;
    }

    if (neg_seed >= 0) {
        res.has_neg_cycle = true;
        int cur = neg_seed;
        for (int i = 0; i < n; i++) {
            if (res.parent[cur] < 0) break;
            cur = res.parent[cur];
        }
        int start = cur;
        int clen = 0;
        long csum = 0;
        while (true) {
            res.cycle_verts[clen++] = cur;
            csum += res.parent_w[cur];
            cur = res.parent[cur];
            if (cur == start || cur < 0 || clen >= n) break;
        }
        res.cycle_len = clen;
        res.cycle_weight = csum;
    }
}

fn bool verify_bellman_ford(Graph* g, int src, long* ref_dist) {
    int n = g.n;
    for (int i = 0; i < n; i++) ref_dist[i] = graph::INF_DIST;
    ref_dist[src] = 0;

    for (int iter = 0; iter < n - 1; iter++) {
        bool changed = false;
        for (int e = 0; e < g.m; e++) {
            int u = g.raw_edges[e].u;
            int v = g.raw_edges[e].v;
            long w = g.raw_edges[e].w;
            if (ref_dist[u] < graph::INF_DIST && ref_dist[u] + w < ref_dist[v]) {
                ref_dist[v] = ref_dist[u] + w;
                changed = true;
            }
        }
        if (!changed) break;
    }

    for (int e = 0; e < g.m; e++) {
        int u = g.raw_edges[e].u;
        int v = g.raw_edges[e].v;
        long w = g.raw_edges[e].w;
        if (ref_dist[u] < graph::INF_DIST && ref_dist[u] + w < ref_dist[v]) {
            return true; // negative cycle present
        }
    }
    return false;
}
