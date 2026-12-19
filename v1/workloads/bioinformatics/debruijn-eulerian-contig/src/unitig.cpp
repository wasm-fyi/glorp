#include "unitig.hpp"

namespace dbg {

void UnitigGraph::add_edge(uint32_t u, uint32_t v) noexcept {
    if (!unitigs[u].out_edges.contains(v)) {
        unitigs[u].out_edges.push_back(v);
    }
    if (!unitigs[v].in_edges.contains(u)) {
        unitigs[v].in_edges.push_back(u);
    }
}

void UnitigGraph::remove_edge(uint32_t u, uint32_t v) noexcept {
    unitigs[u].out_edges.remove_first(v);
    unitigs[v].in_edges.remove_first(u);
}

void UnitigGraph::kill_unitig(uint32_t u) noexcept {
    if (!unitigs[u].alive) return;
    Unitig& utg = unitigs[u];
    for (uint32_t i = 0; i < utg.in_edges.size(); ++i) {
        uint32_t p = utg.in_edges[i];
        if (p != u) unitigs[p].out_edges.remove_first(u);
    }
    for (uint32_t i = 0; i < utg.out_edges.size(); ++i) {
        uint32_t c = utg.out_edges[i];
        if (c != u) unitigs[c].in_edges.remove_first(u);
    }
    utg.in_edges.clear();
    utg.out_edges.clear();
    utg.seq.clear();
    utg.alive = false;
    utg.is_circular = false;
}

uint32_t UnitigGraph::count_alive() const noexcept {
    uint32_t n = 0u;
    for (uint32_t i = 0; i < unitigs.size(); ++i) {
        if (unitigs[i].alive) ++n;
    }
    return n;
}

uint32_t UnitigGraph::bulk_mean_cov_x100() const noexcept {
    uint64_t total_cov = 0u;
    uint64_t total_kmers = 0u;
    for (uint32_t i = 0; i < unitigs.size(); ++i) {
        const Unitig& u = unitigs[i];
        if (u.alive && u.seq.len >= 3u * K) {
            total_cov += u.total_cov;
            total_kmers += u.kmer_count;
        }
    }
    if (total_kmers == 0u) {
        for (uint32_t i = 0; i < unitigs.size(); ++i) {
            const Unitig& u = unitigs[i];
            if (u.alive) {
                total_cov += u.total_cov;
                total_kmers += u.kmer_count;
            }
        }
    }
    return total_kmers ? static_cast<uint32_t>((total_cov * 100ULL) / total_kmers) : 0u;
}

void UnitigGraph::build_from_kmer_graph(KmerGraph& kg) noexcept {
    unitigs.clear();
    kg.reset_visited();

    uint32_t cap = kg.capacity();
    KmerEntry* entries = kg.entries();

    Vec<uint32_t> slot_to_uid;
    slot_to_uid.resize(cap, UINT32_MAX);
    Vec<uint32_t> uid_last_slot;

    /* Pass 1: Trace maximal non-branching paths from every unitig start node */
    for (uint32_t slot = 0; slot < cap; ++slot) {
        if (entries[slot].state != 1u) continue;

        uint32_t in_d = popcount4(entries[slot].in_mask);
        bool is_start = (in_d != 1u);
        if (!is_start) {
            uint8_t prev_b = ctz4(entries[slot].in_mask);
            uint32_t prev_slot = kg.find_active(kmer_push_left(entries[slot].kmer, prev_b));
            if (prev_slot == UINT32_MAX || popcount4(entries[prev_slot].out_mask) != 1u) {
                is_start = true;
            }
        }
        if (!is_start) continue;

        uint32_t uid = unitigs.size();
        Unitig u;
        u.id = uid;
        u.alive = true;
        u.is_circular = false;
        u.seq.append_kmer(entries[slot].kmer, K);
        u.kmer_count = 1u;
        u.total_cov = entries[slot].count;
        u.min_cov = entries[slot].count;
        u.max_cov = entries[slot].count;

        entries[slot].state = 2u;
        slot_to_uid[slot] = uid;
        uint32_t cur_slot = slot;

        while (popcount4(entries[cur_slot].out_mask) == 1u) {
            uint8_t nb = ctz4(entries[cur_slot].out_mask);
            uint64_t next_kmer = kmer_push_right(entries[cur_slot].kmer, nb);
            uint32_t next_slot = kg.find_active(next_kmer);
            if (next_slot == UINT32_MAX) break;
            if (popcount4(entries[next_slot].in_mask) != 1u) break;
            if (entries[next_slot].state == 2u) break;

            u.seq.push_base(nb);
            uint32_t c = entries[next_slot].count;
            ++u.kmer_count;
            u.total_cov += c;
            if (c < u.min_cov) u.min_cov = c;
            if (c > u.max_cov) u.max_cov = c;

            entries[next_slot].state = 2u;
            slot_to_uid[next_slot] = uid;
            cur_slot = next_slot;
        }

        unitigs.push_back(static_cast<Unitig&&>(u));
        uid_last_slot.push_back(cur_slot);
    }

    /* Pass 2: Trace pure isolated circular paths (all nodes have in_deg == 1 && out_deg == 1) */
    for (uint32_t slot = 0; slot < cap; ++slot) {
        if (entries[slot].state != 1u) continue;

        /* Find lexicographically smallest k-mer on this cycle for deterministic rotation */
        uint32_t min_slot = slot;
        uint64_t min_kmer = entries[slot].kmer;
        uint32_t cur = slot;
        uint32_t guard = 0u;
        while (guard < cap) {
            ++guard;
            uint8_t nb = ctz4(entries[cur].out_mask);
            uint32_t nxt = kg.find_active(kmer_push_right(entries[cur].kmer, nb));
            if (nxt == UINT32_MAX || nxt == slot) break;
            if (entries[nxt].kmer < min_kmer) {
                min_kmer = entries[nxt].kmer;
                min_slot = nxt;
            }
            cur = nxt;
        }

        uint32_t uid = unitigs.size();
        Unitig u;
        u.id = uid;
        u.alive = true;
        u.is_circular = true;
        u.seq.append_kmer(entries[min_slot].kmer, K);
        u.kmer_count = 1u;
        u.total_cov = entries[min_slot].count;
        u.min_cov = entries[min_slot].count;
        u.max_cov = entries[min_slot].count;

        entries[min_slot].state = 2u;
        slot_to_uid[min_slot] = uid;
        uint32_t cur_slot = min_slot;

        while (true) {
            uint8_t nb = ctz4(entries[cur_slot].out_mask);
            uint32_t next_slot = kg.find_active(kmer_push_right(entries[cur_slot].kmer, nb));
            if (next_slot == UINT32_MAX || entries[next_slot].state == 2u) break;

            u.seq.push_base(nb);
            uint32_t c = entries[next_slot].count;
            ++u.kmer_count;
            u.total_cov += c;
            if (c < u.min_cov) u.min_cov = c;
            if (c > u.max_cov) u.max_cov = c;

            entries[next_slot].state = 2u;
            slot_to_uid[next_slot] = uid;
            cur_slot = next_slot;
        }

        unitigs.push_back(static_cast<Unitig&&>(u));
        uid_last_slot.push_back(cur_slot);
    }

    /* Pass 3: Connect directed unitig adjacency edges */
    for (uint32_t uid = 0; uid < unitigs.size(); ++uid) {
        uint32_t last_slot = uid_last_slot[uid];
        uint8_t om = entries[last_slot].out_mask;
        uint64_t last_kmer = entries[last_slot].kmer;
        for (uint8_t b = 0u; b < 4u; ++b) {
            if ((om >> b) & 1u) {
                uint32_t next_slot = kg.find_active(kmer_push_right(last_kmer, b));
                if (next_slot != UINT32_MAX) {
                    uint32_t target = slot_to_uid[next_slot];
                    if (target != UINT32_MAX) {
                        add_edge(uid, target);
                    }
                }
            }
        }
    }
}

uint32_t UnitigGraph::compact_linear_chains() noexcept {
    uint32_t total_merges = 0u;
    bool changed = true;
    while (changed) {
        changed = false;
        for (uint32_t u = 0; u < unitigs.size(); ++u) {
            if (!unitigs[u].alive) continue;
            if (unitigs[u].out_edges.size() != 1u) continue;

            uint32_t v = unitigs[u].out_edges[0];
            if (v == u || !unitigs[v].alive) continue;
            if (unitigs[v].in_edges.size() != 1u) continue;
            if (unitigs[v].in_edges[0] != u) continue;

            /* Merge v into u (overlap of K-1 bases) */
            Unitig& uu = unitigs[u];
            Unitig& vv = unitigs[v];

            if (vv.seq.len > K_MINUS_1) {
                uu.seq.append_slice(vv.seq, K_MINUS_1, vv.seq.len - K_MINUS_1);
            }
            uu.kmer_count += vv.kmer_count;
            uu.total_cov += vv.total_cov;
            if (vv.min_cov < uu.min_cov) uu.min_cov = vv.min_cov;
            if (vv.max_cov > uu.max_cov) uu.max_cov = vv.max_cov;

            /* Redirect outgoing edges of v onto u */
            uu.out_edges.clear();
            for (uint32_t i = 0; i < vv.out_edges.size(); ++i) {
                uint32_t w = vv.out_edges[i];
                if (!uu.out_edges.contains(w)) {
                    uu.out_edges.push_back(w);
                }
                /* Replace v with u in w.in_edges */
                Vec<uint32_t>& win = unitigs[w].in_edges;
                bool had_u = win.contains(u);
                if (had_u) {
                    win.remove_first(v);
                } else {
                    for (uint32_t j = 0; j < win.size(); ++j) {
                        if (win[j] == v) {
                            win[j] = u;
                            break;
                        }
                    }
                }
                if (w == u) {
                    uu.is_circular = true;
                }
            }

            vv.in_edges.clear();
            vv.out_edges.clear();
            vv.seq.clear();
            vv.alive = false;
            vv.is_circular = false;

            ++total_merges;
            changed = true;
        }
    }
    return total_merges;
}

} // namespace dbg
