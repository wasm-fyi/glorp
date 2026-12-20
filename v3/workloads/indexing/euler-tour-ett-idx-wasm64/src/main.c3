module main;
import ett;

const uint REF_N = 128;

// Exact adjacency matrix reference oracle for small-forest cross-validation
bool[REF_N * REF_N] ref_adj;
bool[REF_N] ref_vis;
uint[REF_N] ref_queue;

fn ulong fnv_mix(ulong h, ulong v) @inline {
    return (h ^ v) * 1099511628211;
}

fn ett::AggVec ref_bfs_component(uint start, uint n) {
    for (uint i = 0; i < n; i++) ref_vis[i] = false;
    uint head = 0;
    uint tail = 0;
    ref_vis[start] = true;
    ref_queue[tail++] = start;

    uint cnt = 0;
    uint sum = 0;
    uint mx = 0;
    uint mask = 0;

    while (head < tail) {
        uint u = ref_queue[head++];
        ett::TreapNode* tn = &ett::g_forest.nodes[u + 1];
        cnt++;
        sum += tn.own_val;
        if (tn.own_val > mx) mx = tn.own_val;
        mask |= tn.own_mask;

        for (uint w = 0; w < n; w++) {
            if (ref_adj[u * REF_N + w] && !ref_vis[w]) {
                ref_vis[w] = true;
                ref_queue[tail++] = w;
            }
        }
    }
    return { cnt, sum, mx, mask };
}

fn uint xorshift(uint* s) @inline {
    uint x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

struct ActiveEdge {
    uint u;
    uint v;
}

ActiveEdge[2048] g_active_list;

fn ulong benchmark() @export("benchmark") {
    ulong hash = 14695981039346656037;
    uint rng = 0x5A17C0DE;

    // Phase 1: Cross-validate ETT against exact BFS reference on 128-node dynamic forest
    ett::init_forest(REF_N);
    for (uint i = 0; i < REF_N * REF_N; i++) ref_adj[i] = false;
    uint act_n = 0;

    for (uint step = 0; step < 600; step++) {
        uint r = xorshift(&rng);
        if ((r % 10) < 6 || act_n == 0) {
            uint u = r % REF_N;
            uint v = (xorshift(&rng)) % REF_N;
            bool ok_ett = ett::link_edge(u, v);
            bool ok_ref = false;
            if (u != v) {
                // Check connectivity via BFS
                ett::AggVec dummy = ref_bfs_component(u, REF_N);
                (void)dummy;
                if (!ref_vis[v]) {
                    ref_adj[u * REF_N + v] = true;
                    ref_adj[v * REF_N + u] = true;
                    g_active_list[act_n++] = { u, v };
                    ok_ref = true;
                }
            }
            if (ok_ett != ok_ref) return 0xDEAD0001;
        } else if ((r % 10) < 9) {
            uint idx = (xorshift(&rng)) % act_n;
            ActiveEdge ae = g_active_list[idx];
            g_active_list[idx] = g_active_list[--act_n];
            if (!ett::cut_edge(ae.u, ae.v)) return 0xDEAD0002;
            ref_adj[ae.u * REF_N + ae.v] = false;
            ref_adj[ae.v * REF_N + ae.u] = false;
        } else {
            uint v = (xorshift(&rng)) % REF_N;
            uint nval = ((xorshift(&rng)) & 2047) + 1;
            uint nmask = 1u << ((xorshift(&rng)) & 31);
            ett::update_vertex(v, nval, nmask);
        }

        if ((step & 15) == 15) {
            uint qv = (xorshift(&rng)) % REF_N;
            ett::AggVec got = ett::query_component(qv);
            ett::AggVec exp = ref_bfs_component(qv, REF_N);
            if (got[0] != exp[0] || got[1] != exp[1] || got[2] != exp[2] || got[3] != exp[3]) {
                return 0xDEAD0003;
            }
            hash = fnv_mix(hash, ((ulong)got[0] << 32) | (ulong)got[1]);
            hash = fnv_mix(hash, ((ulong)got[2] << 32) | (ulong)got[3]);
        }
    }

    // Phase 2: Large-scale 2048-node dynamic forest with link/cut/subtree-split & updates
    ett::init_forest(ett::MAX_VERTS);
    act_n = 0;

    // Build initial random spanning forest (~1500 edges)
    for (uint i = 1; i < ett::MAX_VERTS; i++) {
        if ((i & 7) == 0) continue; // leave multiple initial trees
        uint p = xorshift(&rng) % i;
        if (ett::link_edge(p, i)) {
            g_active_list[act_n++] = { p, i };
        }
    }

    // 4000 dynamic link/cut/update/query mutations
    for (uint op = 0; op < 4000; op++) {
        uint r = xorshift(&rng);
        uint kind = r & 7;
        if (kind < 3 && act_n > 0) {
            // Cut a random edge and query both resulting subtrees!
            uint idx = xorshift(&rng) % act_n;
            ActiveEdge ae = g_active_list[idx];
            g_active_list[idx] = g_active_list[--act_n];
            if (!ett::cut_edge(ae.u, ae.v)) return 0xDEAD0004;
            if (ett::connected(ae.u, ae.v)) return 0xDEAD0005;

            ett::AggVec au = ett::query_component(ae.u);
            ett::AggVec av = ett::query_component(ae.v);
            hash = fnv_mix(hash, ((ulong)au[0] << 32) | (ulong)au[1]);
            hash = fnv_mix(hash, ((ulong)av[2] << 32) | (ulong)av[3]);
        } else if (kind < 6) {
            // Link two vertices if disconnected
            uint u = xorshift(&rng) % ett::MAX_VERTS;
            uint v = xorshift(&rng) % ett::MAX_VERTS;
            if (ett::link_edge(u, v)) {
                g_active_list[act_n++] = { u, v };
                if (!ett::connected(u, v)) return 0xDEAD0006;
            }
        } else {
            // Point update + component query
            uint v = xorshift(&rng) % ett::MAX_VERTS;
            uint nv = (xorshift(&rng) & 4095) + 1;
            uint nm = 1u << (xorshift(&rng) & 31);
            ett::update_vertex(v, nv, nm);
            ett::AggVec q = ett::query_component(v);
            hash = fnv_mix(hash, ((ulong)q[0] << 32) | (ulong)q[1]);
        }
    }

    hash = fnv_mix(hash, (ulong)ett::g_forest.active_edges);
    return hash;
}
