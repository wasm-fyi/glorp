#include "simplify.hpp"

namespace dbg {

uint32_t banded_edit_distance(const DnaSeq& a, const DnaSeq& b, uint32_t max_band) noexcept {
    uint32_t n = a.len;
    uint32_t m = b.len;
    if (abs_diff(n, m) > max_band) return max_band + 1u;
    if (n == 0u) return m;
    if (m == 0u) return n;

    constexpr uint32_t INF = 1000000u;
    uint32_t width = 2u * max_band + 1u;
    Vec<uint32_t> prev;
    Vec<uint32_t> curr;
    prev.resize(width, INF);
    curr.resize(width, INF);

    /* Row 0: j in [0, min(m, max_band)] */
    for (uint32_t j = 0; j <= m && j <= max_band; ++j) {
        prev[j + max_band] = j;
    }

    for (uint32_t i = 1u; i <= n; ++i) {
        for (uint32_t k = 0; k < width; ++k) curr[k] = INF;

        uint32_t j_lo = (i > max_band) ? (i - max_band) : 0u;
        uint32_t j_hi = min_val(m, i + max_band);
        uint32_t row_min = INF;

        for (uint32_t j = j_lo; j <= j_hi; ++j) {
            uint32_t diag = (j + max_band) - i;
            uint32_t best = INF;

            if (j == 0u) {
                best = i;
            } else {
                /* Match / substitution: (i-1, j-1) has same diag */
                uint32_t sub = prev[diag];
                if (sub < INF) {
                    sub += (a.get(i - 1u) == b.get(j - 1u)) ? 0u : 1u;
                    if (sub < best) best = sub;
                }
                /* Deletion from a: (i-1, j) has diag + 1 */
                if (diag + 1u < width && prev[diag + 1u] < INF) {
                    uint32_t del = prev[diag + 1u] + 1u;
                    if (del < best) best = del;
                }
                /* Insertion into a: (i, j-1) has diag - 1 */
                if (diag > 0u && curr[diag - 1u] < INF) {
                    uint32_t ins = curr[diag - 1u] + 1u;
                    if (ins < best) best = ins;
                }
            }
            curr[diag] = best;
            if (best < row_min) row_min = best;
        }

        if (row_min > max_band) return max_band + 1u;
        swap_val(prev, curr);
    }

    uint32_t final_diag = (m + max_band) - n;
    return final_diag < width ? prev[final_diag] : (max_band + 1u);
}

static uint32_t prune_tips(UnitigGraph& g, SimplifyStats& stats) noexcept {
    constexpr uint32_t MAX_TIP_LEN = 2u * K + 15u; /* 65 bp */
    uint32_t bulk_cov = g.bulk_mean_cov_x100();
    uint32_t cov_thresh = max_val((bulk_cov * 50u) / 100u, 450u);
    uint32_t iso_cov_thresh = max_val((bulk_cov * 30u) / 100u, 300u);

    struct TipCand {
        uint32_t id;
        uint32_t cov;
        uint32_t len;
    };
    Vec<TipCand> cands;
    for (uint32_t i = 0; i < g.unitigs.size(); ++i) {
        const Unitig& u = g.unitigs[i];
        if (!u.alive || u.is_circular) continue;
        bool fwd_tip = u.out_edges.empty() && !u.in_edges.empty();
        bool rev_tip = u.in_edges.empty() && !u.out_edges.empty();
        bool isolated = u.in_edges.empty() && u.out_edges.empty();
        if (!fwd_tip && !rev_tip && !isolated) continue;

        uint32_t cov = u.cov_x100();
        if (isolated) {
            if (u.seq.len <= K + 14u && cov < iso_cov_thresh) {
                cands.push_back(TipCand{i, cov, u.seq.len});
            }
        } else {
            if (u.seq.len <= MAX_TIP_LEN && cov < cov_thresh) {
                cands.push_back(TipCand{i, cov, u.seq.len});
            }
        }
    }

    heapsort(cands.data(), cands.size(), [](const TipCand& a, const TipCand& b) {
        if (a.cov != b.cov) return a.cov < b.cov;
        if (a.len != b.len) return a.len < b.len;
        return a.id < b.id;
    });

    uint32_t pruned = 0u;
    for (uint32_t ci = 0; ci < cands.size(); ++ci) {
        uint32_t uid = cands[ci].id;
        const Unitig& u = g.unitigs[uid];
        if (!u.alive || u.is_circular) continue;

        bool fwd_tip = u.out_edges.empty() && !u.in_edges.empty();
        bool rev_tip = u.in_edges.empty() && !u.out_edges.empty();
        bool isolated = u.in_edges.empty() && u.out_edges.empty();

        bool safe_to_prune = false;
        if (isolated) {
            safe_to_prune = (u.seq.len <= K + 14u && u.cov_x100() < iso_cov_thresh);
        } else if (fwd_tip) {
            /* Must have at least one parent with a competing stronger/longer outgoing branch */
            uint32_t u_cov = u.cov_x100();
            for (uint32_t pi = 0; pi < u.in_edges.size(); ++pi) {
                const Unitig& p = g.unitigs[u.in_edges[pi]];
                if (!p.alive || p.out_edges.size() < 2u) continue;
                for (uint32_t si = 0; si < p.out_edges.size(); ++si) {
                    uint32_t sib_id = p.out_edges[si];
                    if (sib_id == uid) continue;
                    const Unitig& sib = g.unitigs[sib_id];
                    if (!sib.alive) continue;
                    if (sib.seq.len > u.seq.len || sib.cov_x100() > u_cov || !sib.out_edges.empty()) {
                        safe_to_prune = true;
                        break;
                    }
                }
                if (safe_to_prune) break;
            }
        } else if (rev_tip) {
            /* Must have at least one child with a competing stronger/longer incoming branch */
            uint32_t u_cov = u.cov_x100();
            for (uint32_t ni = 0; ni < u.out_edges.size(); ++ni) {
                const Unitig& c = g.unitigs[u.out_edges[ni]];
                if (!c.alive || c.in_edges.size() < 2u) continue;
                for (uint32_t si = 0; si < c.in_edges.size(); ++si) {
                    uint32_t sib_id = c.in_edges[si];
                    if (sib_id == uid) continue;
                    const Unitig& sib = g.unitigs[sib_id];
                    if (!sib.alive) continue;
                    if (sib.seq.len > u.seq.len || sib.cov_x100() > u_cov || !sib.in_edges.empty()) {
                        safe_to_prune = true;
                        break;
                    }
                }
                if (safe_to_prune) break;
            }
        }

        if (safe_to_prune) {
            stats.tip_bases_removed += u.added_bp();
            g.kill_unitig(uid);
            ++stats.tips_pruned;
            ++pruned;
        }
    }
    return pruned;
}

static constexpr uint32_t MAX_PATH_NODES = 6u;
static constexpr uint32_t MAX_BUBBLE_BP = 4u * K + 40u; /* 140 bp */
static constexpr uint32_t MAX_LEN_DIFF = 4u;

struct BubblePath {
    uint32_t branch_root = UINT32_MAX;
    uint32_t added_bp = 0u;
    uint32_t steps = 0u; /* count of intermediate unitigs (excluding src & sink) */
    uint32_t nodes[MAX_PATH_NODES];
};

struct SearchState {
    uint32_t node = 0u;
    BubblePath path;
};

struct NodeVisit {
    uint32_t gen = 0u;
    uint32_t count = 0u;
    BubblePath paths[2];
};

static bool path_contains_node(const BubblePath& p, uint32_t id) noexcept {
    for (uint32_t i = 0; i < p.steps; ++i) {
        if (p.nodes[i] == id) return true;
    }
    return false;
}

static bool paths_disjoint(const BubblePath& a, const BubblePath& b) noexcept {
    for (uint32_t i = 0; i < a.steps; ++i) {
        if (path_contains_node(b, a.nodes[i])) return false;
    }
    return true;
}

static DnaSeq build_branch_seq(const UnitigGraph& g, uint32_t src, const BubblePath& p) noexcept {
    const Unitig& s = g.unitigs[src];
    DnaSeq out;
    out.reserve_bases(K_MINUS_1 + p.added_bp);
    if (s.seq.len >= K_MINUS_1) {
        out.append_slice(s.seq, s.seq.len - K_MINUS_1, K_MINUS_1);
    }
    for (uint32_t i = 0; i < p.steps; ++i) {
        const Unitig& u = g.unitigs[p.nodes[i]];
        if (u.seq.len > K_MINUS_1) {
            out.append_slice(u.seq, K_MINUS_1, u.seq.len - K_MINUS_1);
        }
    }
    return out;
}

static uint32_t path_mean_cov_x100(const UnitigGraph& g, const BubblePath& p) noexcept {
    if (p.steps == 0u) return UINT32_MAX / 2u; /* direct edge */
    uint64_t tcov = 0u;
    uint64_t tkm = 0u;
    for (uint32_t i = 0; i < p.steps; ++i) {
        const Unitig& u = g.unitigs[p.nodes[i]];
        tcov += u.total_cov;
        tkm += u.kmer_count;
    }
    return tkm ? static_cast<uint32_t>((tcov * 100ULL) / tkm) : 0u;
}

static uint64_t path_total_cov(const UnitigGraph& g, const BubblePath& p) noexcept {
    uint64_t tcov = 0u;
    for (uint32_t i = 0; i < p.steps; ++i) {
        tcov += g.unitigs[p.nodes[i]].total_cov;
    }
    return tcov;
}

static int compare_canonical_seq(const DnaSeq& a, const DnaSeq& b) noexcept {
    DnaSeq rca = a.revcomp();
    DnaSeq rcb = b.revcomp();
    const DnaSeq& ca = (compare_seq(a, rca) <= 0) ? a : rca;
    const DnaSeq& cb = (compare_seq(b, rcb) <= 0) ? b : rcb;
    return compare_seq(ca, cb);
}

static bool pq_less(const SearchState& a, const SearchState& b) noexcept {
    if (a.path.added_bp != b.path.added_bp) return a.path.added_bp < b.path.added_bp;
    if (a.path.steps != b.path.steps) return a.path.steps < b.path.steps;
    if (a.node != b.node) return a.node < b.node;
    return a.path.branch_root < b.path.branch_root;
}

static void pq_push(Vec<SearchState>& heap, const SearchState& st) noexcept {
    heap.push_back(st);
    uint32_t i = heap.size() - 1u;
    while (i > 0u) {
        uint32_t p = (i - 1u) >> 1;
        if (pq_less(heap[i], heap[p])) {
            swap_val(heap[i], heap[p]);
            i = p;
        } else {
            break;
        }
    }
}

static SearchState pq_pop(Vec<SearchState>& heap) noexcept {
    SearchState top = heap[0];
    if (heap.size() == 1u) {
        heap.pop_back();
        return top;
    }
    heap[0] = heap.back();
    heap.pop_back();
    uint32_t n = heap.size();
    uint32_t i = 0u;
    while (true) {
        uint32_t l = (i << 1) + 1u;
        uint32_t r = l + 1u;
        uint32_t sm = i;
        if (l < n && pq_less(heap[l], heap[sm])) sm = l;
        if (r < n && pq_less(heap[r], heap[sm])) sm = r;
        if (sm != i) {
            swap_val(heap[i], heap[sm]);
            i = sm;
        } else {
            break;
        }
    }
    return top;
}

static uint32_t pop_bubbles(UnitigGraph& g, SimplifyStats& stats) noexcept {
    uint32_t n_utg = g.unitigs.size();
    Vec<NodeVisit> visits;
    visits.resize(n_utg);
    uint32_t cur_gen = 0u;
    Vec<SearchState> pq;
    pq.reserve(64u);

    uint32_t popped = 0u;

    for (uint32_t src = 0; src < n_utg; ++src) {
        if (!g.unitigs[src].alive) continue;
        if (g.unitigs[src].out_edges.size() < 2u) continue;

        ++cur_gen;
        pq.clear();

        /* Seed bounded Dijkstra from each direct outgoing neighbor of src */
        const Vec<uint32_t>& outs = g.unitigs[src].out_edges;
        for (uint32_t i = 0; i < outs.size(); ++i) {
            uint32_t c = outs[i];
            if (c == src || !g.unitigs[c].alive) continue;
            SearchState st;
            st.node = c;
            st.path.branch_root = c;
            st.path.added_bp = 0u;
            st.path.steps = 0u;
            pq_push(pq, st);
        }

        bool found_bubble = false;
        uint32_t expansions = 0u;

        while (!pq.empty() && expansions < 256u) {
            SearchState cur = pq_pop(pq);
            ++expansions;
            uint32_t v = cur.node;
            if (!g.unitigs[v].alive || v == src) continue;

            NodeVisit& nv = visits[v];
            if (nv.gen != cur_gen) {
                nv.gen = cur_gen;
                nv.count = 0u;
            }

            /* Check if v was already reached via a distinct branch_root */
            bool dup_root = false;
            for (uint32_t k = 0; k < nv.count; ++k) {
                if (nv.paths[k].branch_root == cur.path.branch_root) {
                    dup_root = true;
                    break;
                }
            }
            if (dup_root) continue;

            if (nv.count == 1u) {
                const BubblePath& p0 = nv.paths[0];
                const BubblePath& p1 = cur.path;

                if ((p0.steps > 0u || p1.steps > 0u) &&
                    abs_diff(p0.added_bp, p1.added_bp) <= MAX_LEN_DIFF &&
                    paths_disjoint(p0, p1)) {
                    DnaSeq s0 = build_branch_seq(g, src, p0);
                    DnaSeq s1 = build_branch_seq(g, src, p1);
                    uint32_t max_len = max_val(s0.len, s1.len);
                    uint32_t ed = banded_edit_distance(s0, s1, 6u);

                    /* Require >= 80% sequence identity */
                    if (ed <= 6u && ed * 5u <= max_len) {
                        uint32_t cov0 = path_mean_cov_x100(g, p0);
                        uint32_t cov1 = path_mean_cov_x100(g, p1);

                        /* Decide winner: higher coverage wins; canonical seq tie-break */
                        bool p0_wins = false;
                        if (cov0 != cov1) {
                            p0_wins = (cov0 > cov1);
                        } else if (p0.steps != p1.steps) {
                            p0_wins = (p0.steps < p1.steps);
                        } else {
                            p0_wins = (compare_canonical_seq(s0, s1) <= 0);
                        }

                        const BubblePath& win = p0_wins ? p0 : p1;
                        const BubblePath& lose = p0_wins ? p1 : p0;

                        /* Fold losing path coverage into winning path's first node if present */
                        if (win.steps > 0u && lose.steps > 0u) {
                            g.unitigs[win.nodes[0]].total_cov += path_total_cov(g, lose);
                        }

                        if (lose.steps == 0u) {
                            /* Losing path is a direct edge src -> v */
                            g.remove_edge(src, v);
                        } else {
                            /* Disconnect entry & exit of losing path */
                            g.remove_edge(src, lose.nodes[0]);
                            g.remove_edge(lose.nodes[lose.steps - 1u], v);

                            /* Remove internal nodes that now have no external connections */
                            for (uint32_t k = 0; k < lose.steps; ++k) {
                                uint32_t nid = lose.nodes[k];
                                if (!g.unitigs[nid].alive) continue;
                                bool has_ext = false;
                                for (uint32_t e = 0; e < g.unitigs[nid].in_edges.size(); ++e) {
                                    if (!path_contains_node(lose, g.unitigs[nid].in_edges[e])) {
                                        has_ext = true;
                                        break;
                                    }
                                }
                                if (!has_ext) {
                                    for (uint32_t e = 0; e < g.unitigs[nid].out_edges.size(); ++e) {
                                        if (!path_contains_node(lose, g.unitigs[nid].out_edges[e])) {
                                            has_ext = true;
                                            break;
                                        }
                                    }
                                }
                                if (!has_ext) {
                                    g.kill_unitig(nid);
                                }
                            }
                        }

                        stats.bubble_bases_removed += lose.added_bp;
                        ++stats.bubbles_popped;
                        ++popped;
                        found_bubble = true;
                        break;
                    }
                }
            }

            if (nv.count < 2u) {
                nv.paths[nv.count++] = cur.path;
            } else {
                continue;
            }

            /* Expand v as an intermediate unitig if within depth & length bounds */
            uint32_t next_bp = cur.path.added_bp + g.unitigs[v].added_bp();
            if (cur.path.steps >= MAX_PATH_NODES || next_bp > MAX_BUBBLE_BP) continue;

            const Vec<uint32_t>& v_outs = g.unitigs[v].out_edges;
            for (uint32_t i = 0; i < v_outs.size(); ++i) {
                uint32_t nxt = v_outs[i];
                if (nxt == src || nxt == v || !g.unitigs[nxt].alive) continue;
                if (path_contains_node(cur.path, nxt)) continue;

                SearchState ns;
                ns.node = nxt;
                ns.path = cur.path;
                ns.path.nodes[ns.path.steps++] = v;
                ns.path.added_bp = next_bp;
                pq_push(pq, ns);
            }
        }

        (void)found_bubble;
    }

    return popped;
}

static uint32_t prune_crosslinks(UnitigGraph& g, SimplifyStats& stats) noexcept {
    uint32_t pruned = 0u;
    uint32_t n = g.unitigs.size();

    for (uint32_t u = 0; u < n; ++u) {
        if (!g.unitigs[u].alive) continue;

        /* Check outgoing branches of u */
        if (g.unitigs[u].out_edges.size() >= 2u) {
            uint64_t sum_cov = 0u;
            uint32_t max_cov = 0u;
            for (uint32_t i = 0; i < g.unitigs[u].out_edges.size(); ++i) {
                uint32_t v = g.unitigs[u].out_edges[i];
                uint32_t c = g.unitigs[v].alive ? g.unitigs[v].cov_x100() : 0u;
                sum_cov += c;
                if (c > max_cov) max_cov = c;
            }
            if (max_cov >= 800u && sum_cov > 0u) {
                Vec<uint32_t> to_drop;
                for (uint32_t i = 0; i < g.unitigs[u].out_edges.size(); ++i) {
                    uint32_t v = g.unitigs[u].out_edges[i];
                    if (!g.unitigs[v].alive) continue;
                    uint32_t vc = g.unitigs[v].cov_x100();
                    if (static_cast<uint64_t>(vc) * 100ULL < sum_cov * 15ULL &&
                        g.unitigs[v].seq.len < 4u * K) {
                        to_drop.push_back(v);
                    }
                }
                for (uint32_t i = 0; i < to_drop.size(); ++i) {
                    if (g.unitigs[u].out_edges.size() <= 1u) break;
                    g.remove_edge(u, to_drop[i]);
                    ++stats.crosslinks_pruned;
                    ++pruned;
                }
            }
        }

        /* Symmetric check for incoming branches into u */
        if (g.unitigs[u].in_edges.size() >= 2u) {
            uint64_t sum_cov = 0u;
            uint32_t max_cov = 0u;
            for (uint32_t i = 0; i < g.unitigs[u].in_edges.size(); ++i) {
                uint32_t v = g.unitigs[u].in_edges[i];
                uint32_t c = g.unitigs[v].alive ? g.unitigs[v].cov_x100() : 0u;
                sum_cov += c;
                if (c > max_cov) max_cov = c;
            }
            if (max_cov >= 800u && sum_cov > 0u) {
                Vec<uint32_t> to_drop;
                for (uint32_t i = 0; i < g.unitigs[u].in_edges.size(); ++i) {
                    uint32_t v = g.unitigs[u].in_edges[i];
                    if (!g.unitigs[v].alive) continue;
                    uint32_t vc = g.unitigs[v].cov_x100();
                    if (static_cast<uint64_t>(vc) * 100ULL < sum_cov * 15ULL &&
                        g.unitigs[v].seq.len < 4u * K) {
                        to_drop.push_back(v);
                    }
                }
                for (uint32_t i = 0; i < to_drop.size(); ++i) {
                    if (g.unitigs[u].in_edges.size() <= 1u) break;
                    g.remove_edge(to_drop[i], u);
                    ++stats.crosslinks_pruned;
                    ++pruned;
                }
            }
        }
    }

    return pruned;
}

SimplifyStats simplify_graph(UnitigGraph& g) noexcept {
    SimplifyStats stats;
    constexpr uint32_t MAX_ROUNDS = 12u;

    for (uint32_t round = 0; round < MAX_ROUNDS; ++round) {
        ++stats.rounds;
        uint32_t m0 = g.compact_linear_chains();
        uint32_t t = prune_tips(g, stats);
        uint32_t m1 = g.compact_linear_chains();
        uint32_t b = pop_bubbles(g, stats);
        uint32_t m2 = g.compact_linear_chains();
        uint32_t x = prune_crosslinks(g, stats);
        uint32_t m3 = g.compact_linear_chains();

        uint32_t merges = m0 + m1 + m2 + m3;
        stats.unitigs_merged += merges;
        if (t == 0u && b == 0u && x == 0u && merges == 0u) {
            break;
        }
    }
    return stats;
}

} // namespace dbg
