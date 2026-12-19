#include "poa_graph.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static void push_i32(int32_t *&arr, int32_t &n, int32_t &cap, int32_t v) {
    if (n >= cap) {
        int32_t nc = cap ? cap * 2 : 4;
        arr = (int32_t *)glorp_realloc(arr, (size_t)nc * sizeof(int32_t));
        cap = nc;
    }
    arr[n++] = v;
}

static void push_u32(uint32_t *&arr, int32_t &n, int32_t &cap, uint32_t v) {
    if (n >= cap) {
        int32_t nc = cap ? cap * 2 : 4;
        arr = (uint32_t *)glorp_realloc(arr, (size_t)nc * sizeof(uint32_t));
        cap = nc;
    }
    arr[n++] = v;
}

void PoaGraph::init(int32_t initial_cap) {
    n_nodes = 0;
    cap_nodes = initial_cap > 32 ? initial_cap : 32;
    nodes = (PoaNode *)glorp_calloc((size_t)cap_nodes, sizeof(PoaNode));

    n_edges = 0;
    cap_edges = cap_nodes * 2;
    edges = (PoaEdge *)glorp_calloc((size_t)cap_edges, sizeof(PoaEdge));

    cap_rank = cap_nodes;
    rank_to_node = (uint32_t *)glorp_malloc((size_t)cap_rank * sizeof(uint32_t));

    n_paths = 0;
    cap_paths = 32;
    paths = (PoaSeqPath *)glorp_calloc((size_t)cap_paths, sizeof(PoaSeqPath));
}

void PoaGraph::destroy() {
    for (int32_t i = 0; i < n_nodes; i++) {
        glorp_free(nodes[i].in_edges);
        glorp_free(nodes[i].out_edges);
        glorp_free(nodes[i].aligned);
    }
    for (int32_t i = 0; i < n_paths; i++) {
        glorp_free(paths[i].nodes);
    }
    glorp_free(nodes);
    glorp_free(edges);
    glorp_free(rank_to_node);
    glorp_free(paths);
    nodes = nullptr;
    edges = nullptr;
    rank_to_node = nullptr;
    paths = nullptr;
    n_nodes = n_edges = n_paths = 0;
}

uint32_t PoaGraph::add_node(uint8_t base) {
    if (n_nodes >= cap_nodes) {
        int32_t nc = cap_nodes * 2;
        PoaNode *nn = (PoaNode *)glorp_realloc(nodes, (size_t)nc * sizeof(PoaNode));
        memset(nn + cap_nodes, 0, (size_t)(nc - cap_nodes) * sizeof(PoaNode));
        nodes = nn;
        cap_nodes = nc;
    }
    uint32_t id = (uint32_t)n_nodes++;
    PoaNode &nd = nodes[id];
    nd.id = id;
    nd.base = base;
    nd.rank = (int32_t)id;
    nd.coverage = 0;
    nd.start_wt = 0;
    nd.end_wt = 0;
    return id;
}

void PoaGraph::add_edge(uint32_t src, uint32_t dst, uint32_t weight) {
    PoaNode &ns = nodes[src];
    for (int32_t i = 0; i < ns.n_out; i++) {
        PoaEdge &e = edges[ns.out_edges[i]];
        if (e.dst == dst) {
            e.weight += weight;
            return;
        }
    }
    if (n_edges >= cap_edges) {
        int32_t nc = cap_edges * 2;
        edges = (PoaEdge *)glorp_realloc(edges, (size_t)nc * sizeof(PoaEdge));
        cap_edges = nc;
    }
    int32_t eid = n_edges++;
    edges[eid] = PoaEdge{src, dst, weight};
    push_i32(nodes[src].out_edges, nodes[src].n_out, nodes[src].cap_out, eid);
    push_i32(nodes[dst].in_edges, nodes[dst].n_in, nodes[dst].cap_in, eid);
}

void PoaGraph::link_aligned_pair(uint32_t a, uint32_t b) {
    if (a == b) return;
    // Collect full equivalence group of `a` (plus `a` itself) and link bidirectionally with `b`
    PoaNode &na = nodes[a];
    for (int32_t i = 0; i < na.n_aligned; i++) {
        if (na.aligned[i] == b) return;
    }
    int32_t prev_cnt = na.n_aligned;
    for (int32_t i = 0; i < prev_cnt; i++) {
        uint32_t peer = na.aligned[i];
        push_u32(nodes[peer].aligned, nodes[peer].n_aligned, nodes[peer].cap_aligned, b);
        push_u32(nodes[b].aligned, nodes[b].n_aligned, nodes[b].cap_aligned, peer);
    }
    push_u32(nodes[a].aligned, nodes[a].n_aligned, nodes[a].cap_aligned, b);
    push_u32(nodes[b].aligned, nodes[b].n_aligned, nodes[b].cap_aligned, a);
}

void PoaGraph::add_alignment(const uint8_t *seq, int32_t len, const int32_t *alignment, uint32_t weight) {
    if (len <= 0) return;

    if (n_paths >= cap_paths) {
        int32_t nc = cap_paths * 2;
        paths = (PoaSeqPath *)glorp_realloc(paths, (size_t)nc * sizeof(PoaSeqPath));
        cap_paths = nc;
    }
    uint32_t *path_nodes = (uint32_t *)glorp_malloc((size_t)len * sizeof(uint32_t));

    int32_t prev_id = -1;
    for (int32_t q = 0; q < len; q++) {
        uint8_t b = seq[q];
        uint32_t cur_id = 0;
        int32_t target = alignment ? alignment[q] : -1;

        if (target >= 0) {
            uint32_t tid = (uint32_t)target;
            if (nodes[tid].base == b) {
                cur_id = tid;
            } else {
                // Search aligned peers at the same MSA column for matching base
                bool found = false;
                for (int32_t k = 0; k < nodes[tid].n_aligned; k++) {
                    uint32_t pid = nodes[tid].aligned[k];
                    if (nodes[pid].base == b) {
                        cur_id = pid;
                        found = true;
                        break;
                    }
                }
                if (!found) {
                    cur_id = add_node(b);
                    link_aligned_pair(tid, cur_id);
                }
            }
        } else {
            cur_id = add_node(b);
        }

        nodes[cur_id].coverage += weight;
        if (q == 0) nodes[cur_id].start_wt += weight;
        if (q == len - 1) nodes[cur_id].end_wt += weight;

        if (prev_id >= 0) {
            add_edge((uint32_t)prev_id, cur_id, weight);
        }
        path_nodes[q] = cur_id;
        prev_id = (int32_t)cur_id;
    }

    paths[n_paths++] = PoaSeqPath{path_nodes, len};
    topological_sort();
}

void PoaGraph::topological_sort() {
    if (n_nodes == 0) return;
    if (n_nodes > cap_rank) {
        cap_rank = n_nodes * 2;
        rank_to_node = (uint32_t *)glorp_realloc(rank_to_node, (size_t)cap_rank * sizeof(uint32_t));
    }

    // Column-supernode Kahn's topological sort: keeps aligned allele peers contiguous
    // while guaranteeing rank(src) < rank(dst) for every directed edge in the POA DAG.
    uint32_t *col_rep = (uint32_t *)glorp_malloc((size_t)n_nodes * sizeof(uint32_t));
    int32_t *in_deg = (int32_t *)glorp_calloc((size_t)n_nodes, sizeof(int32_t));
    uint8_t *is_rep = (uint8_t *)glorp_calloc((size_t)n_nodes, 1);

    for (int32_t u = 0; u < n_nodes; u++) {
        uint32_t rep = (uint32_t)u;
        for (int32_t k = 0; k < nodes[u].n_aligned; k++) {
            if (nodes[u].aligned[k] < rep) rep = nodes[u].aligned[k];
        }
        col_rep[u] = rep;
        if (rep == (uint32_t)u) is_rep[u] = 1;
    }

    for (int32_t i = 0; i < n_edges; i++) {
        uint32_t rc_dst = col_rep[edges[i].dst];
        in_deg[rc_dst]++;
    }

    uint32_t *queue = (uint32_t *)glorp_malloc((size_t)(n_nodes + 16) * sizeof(uint32_t));
    int32_t qh = 0, qt = 0;
    for (int32_t u = 0; u < n_nodes; u++) {
        if (is_rep[u] && in_deg[u] == 0) {
            queue[qt++] = (uint32_t)u;
        }
    }

    int32_t out_idx = 0;
    while (qh < qt) {
        uint32_t rep = queue[qh++];
        // Emit canonical column representative followed by all aligned peers
        nodes[rep].rank = out_idx;
        rank_to_node[out_idx++] = rep;
        for (int32_t i = 0; i < nodes[rep].n_out; i++) {
            uint32_t dst_rep = col_rep[edges[nodes[rep].out_edges[i]].dst];
            if (--in_deg[dst_rep] == 0) queue[qt++] = dst_rep;
        }
        for (int32_t k = 0; k < nodes[rep].n_aligned; k++) {
            uint32_t peer = nodes[rep].aligned[k];
            nodes[peer].rank = out_idx;
            rank_to_node[out_idx++] = peer;
            for (int32_t i = 0; i < nodes[peer].n_out; i++) {
                uint32_t dst_rep = col_rep[edges[nodes[peer].out_edges[i]].dst];
                if (--in_deg[dst_rep] == 0) queue[qt++] = dst_rep;
            }
        }
    }

    glorp_free(col_rep);
    glorp_free(in_deg);
    glorp_free(is_rep);
    glorp_free(queue);
}

PoaConsensus PoaGraph::generate_consensus() const {
    PoaConsensus cons{nullptr, nullptr, 0, 0};
    if (n_nodes == 0) return cons;

    // Lee (2003) / SPOA heaviest-bundle dynamic programming with branch-support weighting:
    // Each node's column support competes with alternative alleles; we maximize accumulated
    // (edge_weight + node_coverage) along a valid DAG path in forward topological order.
    int32_t *scores = (int32_t *)glorp_malloc((size_t)n_nodes * sizeof(int32_t));
    int32_t *prev_node = (int32_t *)glorp_malloc((size_t)n_nodes * sizeof(int32_t));
    for (int32_t i = 0; i < n_nodes; i++) {
        scores[i] = -1;
        prev_node[i] = -1;
    }

    int32_t best_end = -1;
    int32_t best_end_score = -1;

    for (int32_t r = 0; r < n_nodes; r++) {
        uint32_t u = rank_to_node[r];
        const PoaNode &nd = nodes[u];
        int32_t best_s = (int32_t)nd.start_wt;
        int32_t best_p = -1;
        uint32_t best_ew = 0;

        for (int32_t i = 0; i < nd.n_in; i++) {
            const PoaEdge &e = edges[nd.in_edges[i]];
            int32_t ps = scores[e.src];
            if (ps < 0) continue;
            int32_t cand = ps + (int32_t)e.weight * 2 + (int32_t)nd.coverage;
            if (cand > best_s || (cand == best_s && e.weight > best_ew)) {
                best_s = cand;
                best_p = (int32_t)e.src;
                best_ew = e.weight;
            }
        }
        scores[u] = best_s;
        prev_node[u] = best_p;

        if (nd.n_out == 0 || nd.end_wt > 0) {
            int32_t term_s = best_s + (int32_t)nd.end_wt;
            if (term_s > best_end_score) {
                best_end_score = term_s;
                best_end = (int32_t)u;
            }
        }
    }

    if (best_end < 0) {
        best_end = (int32_t)rank_to_node[n_nodes - 1];
        best_end_score = scores[best_end];
    }

    // Backtrack heaviest bundle path
    uint32_t *rev_ids = (uint32_t *)glorp_malloc((size_t)n_nodes * sizeof(uint32_t));
    int32_t clen = 0;
    for (int32_t cur = best_end; cur >= 0 && clen < n_nodes; cur = prev_node[cur]) {
        rev_ids[clen++] = (uint32_t)cur;
    }

    cons.len = clen;
    cons.total_score = best_end_score;
    cons.seq = (uint8_t *)glorp_malloc((size_t)clen);
    cons.coverage = (uint32_t *)glorp_malloc((size_t)clen * sizeof(uint32_t));
    for (int32_t i = 0; i < clen; i++) {
        uint32_t id = rev_ids[clen - 1 - i];
        cons.seq[i] = nodes[id].base;
        cons.coverage[i] = nodes[id].coverage;
    }

    glorp_free(rev_ids);
    glorp_free(scores);
    glorp_free(prev_node);
    return cons;
}

PoaMsaSummary PoaGraph::summarize_msa() const {
    PoaMsaSummary sum{0, n_paths, 0, 0, 0, 0};
    if (n_nodes == 0 || n_paths == 0) return sum;

    // Assign each aligned-node equivalence class a single MSA column index
    int32_t *node_col = (int32_t *)glorp_malloc((size_t)n_nodes * sizeof(int32_t));
    for (int32_t i = 0; i < n_nodes; i++) node_col[i] = -1;

    int32_t n_cols = 0;
    for (int32_t r = 0; r < n_nodes; r++) {
        uint32_t u = rank_to_node[r];
        if (node_col[u] >= 0) continue;
        int32_t col = n_cols++;
        node_col[u] = col;
        for (int32_t k = 0; k < nodes[u].n_aligned; k++) {
            uint32_t peer = nodes[u].aligned[k];
            if (node_col[peer] < 0) node_col[peer] = col;
        }
    }
    sum.num_cols = n_cols;

    uint8_t *row_buf = (uint8_t *)glorp_malloc((size_t)n_cols);
    uint32_t *col_base_counts = (uint32_t *)glorp_calloc((size_t)(n_cols * 5), sizeof(uint32_t));

    uint64_t h = 0x504F414D53413634ULL;
    for (int32_t s = 0; s < n_paths; s++) {
        memset(row_buf, 4, (size_t)n_cols); // 4 = '-' gap
        const PoaSeqPath &p = paths[s];
        for (int32_t k = 0; k < p.len; k++) {
            uint32_t nid = p.nodes[k];
            int32_t col = node_col[nid];
            if (col >= 0 && col < n_cols) {
                row_buf[col] = nodes[nid].base;
            }
        }
        for (int32_t c = 0; c < n_cols; c++) {
            uint8_t v = row_buf[c];
            col_base_counts[c * 5 + v]++;
            if (v == 4) sum.gap_cells++;
        }
        uint64_t rh = XXH64(row_buf, (size_t)n_cols, (uint64_t)(s + 1));
        uint64_t pair[2] = {h, rh};
        h = XXH64(pair, sizeof(pair), 0x123456789ABCDEF0ULL);
    }

    for (int32_t c = 0; c < n_cols; c++) {
        uint32_t non_zero = 0;
        uint32_t max_b = 0;
        for (int b = 0; b < 4; b++) {
            uint32_t cnt = col_base_counts[c * 5 + b];
            if (cnt > 0) non_zero++;
            if (cnt > max_b) max_b = cnt;
        }
        if (max_b * 10 >= (uint32_t)n_paths * 8) {
            sum.conserved_cols++;
        } else if (non_zero >= 2) {
            sum.polymorphic_cols++;
        }
    }

    sum.msa_hash = h;
    glorp_free(col_base_counts);
    glorp_free(row_buf);
    glorp_free(node_col);
    return sum;
}
