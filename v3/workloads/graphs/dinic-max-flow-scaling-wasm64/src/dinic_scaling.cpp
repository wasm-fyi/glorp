#include "dinic_scaling.hpp"
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"

namespace {

struct DinicState {
    FlowNetwork *net;
    int32_t source;
    int32_t sink;
    int32_t *level;
    int32_t *cur;
    int32_t *queue;
    uint64_t scale;

    bool bfs() {
        for (int32_t i = 0; i < net->n; ++i) {
            level[i] = -1;
        }
        int32_t head = 0;
        int32_t tail = 0;
        level[source] = 0;
        queue[tail++] = source;

        while (head < tail) {
            int32_t u = queue[head++];
            int32_t next_lvl = level[u] + 1;
            for (int32_t e = net->head[u]; e != -1; e = net->edges[e].next) {
                const ResidualEdge &re = net->edges[e];
                if (re.cap >= scale && level[re.to] == -1) {
                    level[re.to] = next_lvl;
                    if (re.to == sink) {
                        return true;
                    }
                    queue[tail++] = re.to;
                }
            }
        }
        return level[sink] != -1;
    }

    uint64_t dfs(int32_t u, uint64_t pushed) {
        if (pushed == 0 || u == sink) {
            return pushed;
        }
        uint64_t total = 0;
        for (int32_t &cid = cur[u]; cid != -1; cid = net->edges[cid].next) {
            ResidualEdge &e = net->edges[cid];
            if (level[e.to] != level[u] + 1 || e.cap < scale) {
                continue;
            }
            uint64_t avail = pushed - total;
            uint64_t lim = e.cap < avail ? e.cap : avail;
            uint64_t tr = dfs(e.to, lim);
            if (tr > 0) {
                e.cap -= tr;
                net->edges[cid ^ 1].cap += tr;
                total += tr;
                if (total == pushed) {
                    return total;
                }
            }
        }
        // Dead-end pruning when no more flow can leave u in this level graph
        level[u] = -1;
        return total;
    }
};

} // namespace

DinicResult run_dinic_capacity_scaling(FlowNetwork &net, int32_t source, int32_t sink) {
    DinicResult res{};
    int32_t *level = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(net.n)));
    int32_t *cur = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(net.n)));
    int32_t *queue = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(net.n)));
    uint64_t *net_flow = static_cast<uint64_t *>(glorp_calloc(static_cast<size_t>(net.n), sizeof(uint64_t)));

    uint64_t scale = 1ULL;
    while ((scale << 1) != 0ULL && (scale << 1) <= net.max_edge_cap) {
        scale <<= 1;
    }
    if (net.max_edge_cap == 0) {
        scale = 0;
    }

    DinicState st{&net, source, sink, level, cur, queue, scale};
    uint64_t max_flow = 0;
    int32_t phases = 0;
    int32_t bfs_runs = 0;

    while (st.scale >= 1ULL) {
        ++phases;
        while (st.bfs()) {
            ++bfs_runs;
            for (int32_t i = 0; i < net.n; ++i) {
                cur[i] = net.head[i];
            }
            max_flow += st.dfs(source, ~0ULL >> 1);
        }
        st.scale >>= 1;
    }

    // Verify flow conservation and compute residual S-cut
    for (int32_t i = 0; i < net.n; ++i) {
        level[i] = 0;
    }
    int32_t qh = 0;
    int32_t qt = 0;
    level[source] = 1;
    queue[qt++] = source;
    while (qh < qt) {
        int32_t u = queue[qh++];
        for (int32_t e = net.head[u]; e != -1; e = net.edges[e].next) {
            if (net.edges[e].cap > 0 && !level[net.edges[e].to]) {
                level[net.edges[e].to] = 1;
                queue[qt++] = net.edges[e].to;
            }
        }
    }

    uint64_t cut_cap = 0;
    int32_t cut_edges = 0;
    uint8_t valid = (level[sink] == 0) ? 1 : 0;

    for (int32_t u = 0; u < net.n; ++u) {
        for (int32_t e = net.head[u]; e != -1; e = net.edges[e].next) {
            if ((e & 1) == 0) {
                const ResidualEdge &re = net.edges[e];
                uint64_t f = re.orig_cap - re.cap;
                if (re.cap > re.orig_cap) {
                    valid = 0;
                }
                net_flow[u] -= f;
                net_flow[re.to] += f;
                if (level[u] && !level[re.to]) {
                    cut_cap += re.orig_cap;
                    ++cut_edges;
                }
            }
        }
    }

    for (int32_t u = 0; u < net.n; ++u) {
        if (u != source && u != sink && net_flow[u] != 0) {
            valid = 0;
        }
    }
    if (cut_cap != max_flow) {
        valid = 0;
    }

    XXH64_state_t xst;
    XXH64_reset(&xst, 0x243f6a8885a308d3ULL);
    for (int32_t e = 0; e < net.m_pairs * 2; e += 2) {
        uint64_t f = net.edges[e].orig_cap - net.edges[e].cap;
        XXH64_update(&xst, &f, sizeof(f));
    }

    res.max_flow = max_flow;
    res.min_cut_cap = cut_cap;
    res.scale_phases = phases;
    res.bfs_runs = bfs_runs;
    res.cut_edges = cut_edges;
    res.valid = valid;
    res.flow_digest = XXH64_digest(&xst);

    glorp_free(net_flow);
    glorp_free(queue);
    glorp_free(cur);
    glorp_free(level);
    return res;
}
