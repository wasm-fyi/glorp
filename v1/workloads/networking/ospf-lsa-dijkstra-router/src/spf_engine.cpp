#include "spf_engine.hpp"
#include "xxhash.h"

namespace ospf {

namespace {

enum class VertexKind : uint8_t {
    ROUTER  = 1,
    NETWORK = 2
};

struct SpfVertex {
    VertexKind       kind;
    uint32_t         id;      /* router_id or DR interface IP */
    const ParsedLsa *lsa;
    uint32_t         dist;
    uint8_t          settled;
    NextHopSet       nexthops;
};

/* Indexed Binary Min-Heap with O(log V) push, pop, decrease_key */
struct SpfMinHeap {
    uint32_t *heap = nullptr;
    int32_t  *pos  = nullptr;
    uint32_t  size = 0;
    uint32_t  cap  = 0;

    void init(uint32_t max_vertices) {
        cap = max_vertices;
        size = 0;
        heap = static_cast<uint32_t *>(glorp_malloc(size_t(cap) * sizeof(uint32_t)));
        pos  = static_cast<int32_t *>(glorp_malloc(size_t(cap) * sizeof(int32_t)));
        for (uint32_t i = 0; i < cap; i++) pos[i] = -1;
    }

    static bool better(const SpfVertex *verts, uint32_t a, uint32_t b) {
        if (verts[a].dist != verts[b].dist) return verts[a].dist < verts[b].dist;
        /* RFC 2328 Section 16.1: Transit networks preferred over routers on cost tie */
        if (verts[a].kind != verts[b].kind) return verts[a].kind == VertexKind::NETWORK;
        return verts[a].id < verts[b].id;
    }

    void swap_nodes(uint32_t i, uint32_t j) {
        uint32_t vi = heap[i];
        uint32_t vj = heap[j];
        heap[i] = vj;
        heap[j] = vi;
        pos[vj] = int32_t(i);
        pos[vi] = int32_t(j);
    }

    void sift_up(const SpfVertex *verts, uint32_t i) {
        while (i > 0u) {
            uint32_t p = (i - 1u) >> 1;
            if (!better(verts, heap[i], heap[p])) break;
            swap_nodes(i, p);
            i = p;
        }
    }

    void sift_down(const SpfVertex *verts, uint32_t i) {
        while (true) {
            uint32_t l = (i << 1) + 1u;
            uint32_t r = l + 1u;
            uint32_t best = i;
            if (l < size && better(verts, heap[l], heap[best])) best = l;
            if (r < size && better(verts, heap[r], heap[best])) best = r;
            if (best == i) break;
            swap_nodes(i, best);
            i = best;
        }
    }

    void push_or_decrease(const SpfVertex *verts, uint32_t v) {
        if (pos[v] >= 0) {
            sift_up(verts, uint32_t(pos[v]));
        } else {
            uint32_t idx = size++;
            heap[idx] = v;
            pos[v] = int32_t(idx);
            sift_up(verts, idx);
        }
    }

    uint32_t pop(const SpfVertex *verts) {
        uint32_t top = heap[0];
        pos[top] = -1;
        size--;
        if (size > 0u) {
            heap[0] = heap[size];
            pos[heap[0]] = 0;
            sift_down(verts, 0u);
        }
        return top;
    }
};

/* Find neighbor's interface IP on a P2P link back to us or on a transit network */
uint32_t find_router_if_ip(const ParsedLsa *rlsa, uint8_t link_type, uint32_t target_id) {
    if (!rlsa || rlsa->hdr.ls_type != LSA_TYPE_ROUTER) return 0u;
    const RouterLsaBody &rb = rlsa->body.router;
    for (uint16_t i = 0; i < rb.num_links; i++) {
        if (rb.links[i].type == link_type && rb.links[i].link_id == target_id) {
            return rb.links[i].link_data;
        }
    }
    return 0u;
}

/* RFC 2328 Section 16.1 Bidirectional Backlink Verification */
bool verify_backlink(const SpfVertex &u, const SpfVertex &w) {
    if (w.kind == VertexKind::ROUTER) {
        const RouterLsaBody &wb = w.lsa->body.router;
        uint8_t want_type = (u.kind == VertexKind::ROUTER) ? RLINK_P2P : RLINK_TRANSIT;
        for (uint16_t i = 0; i < wb.num_links; i++) {
            if (wb.links[i].type == want_type && wb.links[i].link_id == u.id) {
                return true;
            }
        }
        return false;
    } else {
        /* W is a Transit Network-LSA: must list U's router_id in attached_routers */
        const NetworkLsaBody &nb = w.lsa->body.network;
        for (uint16_t i = 0; i < nb.num_attached; i++) {
            if (nb.attached_routers[i] == u.id) return true;
        }
        return false;
    }
}

void install_or_update_fib(Vec<FibEntry> &fib, uint32_t net, uint32_t mask, RoutePathType ptype,
                           uint32_t area_id, uint32_t cost, uint32_t type2_cost, const NextHopSet &nhs) {
    uint32_t masked_net = net & mask;
    uint8_t plen = mask_to_plen(mask);

    for (uint32_t i = 0; i < fib.len; i++) {
        FibEntry &e = fib[i];
        if (e.network == masked_net && e.mask == mask) {
            /* RFC 2328 Route Preference: INTRA > INTER > E1 > E2 */
            if (uint8_t(ptype) < uint8_t(e.path_type)) {
                e.path_type = ptype;
                e.area_id = area_id;
                e.cost = cost;
                e.type2_cost = type2_cost;
                e.nexthops = nhs;
                return;
            }
            if (uint8_t(ptype) > uint8_t(e.path_type)) return;

            /* Same path type: compare metric (E2 compares type2_cost first, then cost) */
            if (ptype == RoutePathType::TYPE2_EXT) {
                if (type2_cost < e.type2_cost || (type2_cost == e.type2_cost && cost < e.cost)) {
                    e.area_id = area_id;
                    e.cost = cost;
                    e.type2_cost = type2_cost;
                    e.nexthops = nhs;
                } else if (type2_cost == e.type2_cost && cost == e.cost) {
                    e.nexthops.merge(nhs);
                }
            } else {
                if (cost < e.cost) {
                    e.area_id = area_id;
                    e.cost = cost;
                    e.nexthops = nhs;
                } else if (cost == e.cost) {
                    e.nexthops.merge(nhs);
                }
            }
            return;
        }
    }

    FibEntry ne;
    ne.network = masked_net;
    ne.mask = mask;
    ne.plen = plen;
    ne.path_type = ptype;
    ne.area_id = area_id;
    ne.cost = cost;
    ne.type2_cost = type2_cost;
    ne.nexthops = nhs;
    fib.push_back(ne);
}

void install_or_update_br(Vec<BorderRouterEntry> &brs, uint32_t rid, uint32_t area_id,
                          uint8_t flags, uint32_t cost, const NextHopSet &nhs) {
    for (uint32_t i = 0; i < brs.len; i++) {
        BorderRouterEntry &b = brs[i];
        if (b.router_id == rid && b.area_id == area_id) {
            if (cost < b.cost) {
                b.cost = cost;
                b.flags |= flags;
                b.nexthops = nhs;
            } else if (cost == b.cost) {
                b.flags |= flags;
                b.nexthops.merge(nhs);
            }
            return;
        }
    }
    BorderRouterEntry nb;
    nb.router_id = rid;
    nb.area_id = area_id;
    nb.flags = flags;
    nb.cost = cost;
    nb.nexthops = nhs;
    brs.push_back(nb);
}

const BorderRouterEntry *find_best_br(const Vec<BorderRouterEntry> &brs, uint32_t rid,
                                      uint32_t area_filter, bool filter_area, uint8_t req_flag) {
    const BorderRouterEntry *best = nullptr;
    for (uint32_t i = 0; i < brs.len; i++) {
        const BorderRouterEntry &b = brs[i];
        if (b.router_id != rid) continue;
        if (filter_area && b.area_id != area_filter) continue;
        if ((b.flags & req_flag) == 0u) continue;
        if (!best || b.cost < best->cost) best = &b;
    }
    return best;
}

void run_area_intra_spf(const Lsdb &lsdb, uint32_t root_router_id, uint32_t area_id, SpfResult &out) {
    Vec<SpfVertex> verts;
    verts.reserve(128u);

    int32_t root_idx = -1;
    for (uint32_t i = 0; i < lsdb.cap; i++) {
        if (!lsdb.slots[i].used) continue;
        const ParsedLsa &l = lsdb.slots[i].lsa;
        if (l.area_id != area_id) continue;
        if (l.hdr.ls_type != LSA_TYPE_ROUTER && l.hdr.ls_type != LSA_TYPE_NETWORK) continue;
        if (l.hdr.ls_age >= LSA_MAX_AGE) continue;

        SpfVertex v;
        v.kind = (l.hdr.ls_type == LSA_TYPE_ROUTER) ? VertexKind::ROUTER : VertexKind::NETWORK;
        v.id = l.hdr.link_state_id;
        v.lsa = &l;
        v.dist = OSPF_LS_INFINITY;
        v.settled = 0u;
        v.nexthops.clear();
        if (v.kind == VertexKind::ROUTER && v.id == root_router_id) {
            root_idx = int32_t(verts.len);
        }
        verts.push_back(v);
    }

    if (root_idx < 0) return;

    auto find_vertex = [&](VertexKind kind, uint32_t id) -> int32_t {
        for (uint32_t i = 0; i < verts.len; i++) {
            if (verts[i].kind == kind && verts[i].id == id) return int32_t(i);
        }
        return -1;
    };

    SpfMinHeap heap;
    heap.init(verts.len);

    verts[uint32_t(root_idx)].dist = 0u;
    heap.push_or_decrease(verts.ptr, uint32_t(root_idx));

    while (heap.size > 0u) {
        uint32_t ui = heap.pop(verts.ptr);
        SpfVertex &u = verts[ui];
        if (u.settled) continue;
        u.settled = 1u;
        out.intra_vertices_settled++;

        if (u.kind == VertexKind::ROUTER) {
            /* Record ABR / ASBR reachability */
            if (ui != uint32_t(root_idx) && (u.lsa->body.router.flags & (RFLAG_B | RFLAG_E))) {
                install_or_update_br(out.border_routers, u.id, area_id,
                                     u.lsa->body.router.flags, u.dist, u.nexthops);
            }

            const RouterLsaBody &rb = u.lsa->body.router;
            for (uint16_t li = 0; li < rb.num_links; li++) {
                const RouterLink &rl = rb.links[li];
                if (rl.type == RLINK_STUB) continue;

                VertexKind wkind = (rl.type == RLINK_TRANSIT) ? VertexKind::NETWORK : VertexKind::ROUTER;
                int32_t wi = find_vertex(wkind, rl.link_id);
                if (wi < 0) continue;
                SpfVertex &w = verts[uint32_t(wi)];
                if (w.settled) continue;

                /* RFC 2328 Backlink Check */
                if (!verify_backlink(u, w)) {
                    out.backlink_rejections++;
                    continue;
                }

                uint32_t nd = u.dist + uint32_t(rl.metric);
                if (nd > w.dist) continue;

                NextHopSet cand_nhs;
                if (ui == uint32_t(root_idx)) {
                    /* Direct neighbor from root */
                    NextHop nh;
                    nh.out_if_ip = rl.link_data;
                    nh.gw_ip = (wkind == VertexKind::ROUTER)
                                   ? find_router_if_ip(w.lsa, RLINK_P2P, root_router_id)
                                   : 0u;
                    cand_nhs.add(nh);
                } else {
                    cand_nhs = u.nexthops;
                }

                if (nd < w.dist) {
                    w.dist = nd;
                    w.nexthops = cand_nhs;
                    heap.push_or_decrease(verts.ptr, uint32_t(wi));
                } else if (nd == w.dist) {
                    w.nexthops.merge(cand_nhs);
                }
            }
        } else {
            /* Transit Network Vertex: install transit subnet into FIB */
            uint32_t mask = u.lsa->body.network.network_mask;
            install_or_update_fib(out.fib, u.id, mask, RoutePathType::INTRA_AREA,
                                  area_id, u.dist, 0u, u.nexthops);

            const NetworkLsaBody &nb = u.lsa->body.network;
            for (uint16_t ai = 0; ai < nb.num_attached; ai++) {
                int32_t wi = find_vertex(VertexKind::ROUTER, nb.attached_routers[ai]);
                if (wi < 0) continue;
                SpfVertex &w = verts[uint32_t(wi)];
                if (w.settled) continue;
                if (!verify_backlink(u, w)) {
                    out.backlink_rejections++;
                    continue;
                }

                uint32_t nd = u.dist; /* Network -> Router transition has cost 0 */
                if (nd > w.dist) continue;

                NextHopSet cand_nhs;
                /* If parent U is directly attached to root (gw_ip == 0), resolve W's interface IP on U */
                bool direct_lan = (u.nexthops.count > 0u && u.nexthops.hops[0].gw_ip == 0u);
                if (direct_lan) {
                    uint32_t w_if = find_router_if_ip(w.lsa, RLINK_TRANSIT, u.id);
                    for (uint8_t h = 0; h < u.nexthops.count; h++) {
                        NextHop nh;
                        nh.out_if_ip = u.nexthops.hops[h].out_if_ip;
                        nh.gw_ip = w_if;
                        cand_nhs.add(nh);
                    }
                } else {
                    cand_nhs = u.nexthops;
                }

                if (nd < w.dist) {
                    w.dist = nd;
                    w.nexthops = cand_nhs;
                    heap.push_or_decrease(verts.ptr, uint32_t(wi));
                } else if (nd == w.dist) {
                    w.nexthops.merge(cand_nhs);
                }
            }
        }
    }

    /* RFC 2328 Section 16.1.1: Install Stub Networks from all settled Router-LSAs */
    for (uint32_t i = 0; i < verts.len; i++) {
        const SpfVertex &v = verts[i];
        if (!v.settled || v.kind != VertexKind::ROUTER) continue;
        const RouterLsaBody &rb = v.lsa->body.router;
        for (uint16_t li = 0; li < rb.num_links; li++) {
            const RouterLink &rl = rb.links[li];
            if (rl.type != RLINK_STUB) continue;

            NextHopSet stub_nhs;
            if (int32_t(i) == root_idx) {
                NextHop nh{ rl.link_id, 0u }; /* directly connected stub */
                stub_nhs.add(nh);
            } else {
                stub_nhs = v.nexthops;
            }
            install_or_update_fib(out.fib, rl.link_id, rl.link_data, RoutePathType::INTRA_AREA,
                                  area_id, v.dist + uint32_t(rl.metric), 0u, stub_nhs);
        }
    }
}

} /* anonymous namespace */

void run_ospf_spf(const Lsdb &lsdb, uint32_t root_router_id, const uint32_t *attached_areas,
                  uint32_t num_areas, SpfResult &out) {
    out.root_router_id = root_router_id;
    out.fib.clear();
    out.border_routers.clear();
    out.lpm_trie.clear();
    out.intra_vertices_settled = 0;
    out.ecmp_routes_count = 0;
    out.backlink_rejections = 0;

    /* Stage 1: Intra-Area SPF across every attached area */
    for (uint32_t a = 0; a < num_areas; a++) {
        run_area_intra_spf(lsdb, root_router_id, attached_areas[a], out);
    }

    /* Stage 2: RFC 2328 Section 16.2 Inter-Area Summary-LSAs (Type 3 & Type 4) */
    for (uint32_t a = 0; a < num_areas; a++) {
        uint32_t area_id = attached_areas[a];
        for (uint32_t i = 0; i < lsdb.cap; i++) {
            if (!lsdb.slots[i].used) continue;
            const ParsedLsa &l = lsdb.slots[i].lsa;
            if (l.area_id != area_id) continue;
            if (l.hdr.ls_type != LSA_TYPE_SUMMARY_NET && l.hdr.ls_type != LSA_TYPE_SUMMARY_ASBR) continue;
            if (l.hdr.adv_router == root_router_id || l.body.summary.metric >= OSPF_LS_INFINITY) continue;

            const BorderRouterEntry *abr = find_best_br(out.border_routers, l.hdr.adv_router,
                                                        area_id, true, RFLAG_B);
            if (!abr) continue;
            uint32_t total_cost = abr->cost + l.body.summary.metric;

            if (l.hdr.ls_type == LSA_TYPE_SUMMARY_NET) {
                install_or_update_fib(out.fib, l.hdr.link_state_id, l.body.summary.network_mask,
                                      RoutePathType::INTER_AREA, area_id, total_cost, 0u, abr->nexthops);
            } else {
                /* Type 4 ASBR-Summary: record remote ASBR reachability */
                install_or_update_br(out.border_routers, l.hdr.link_state_id, area_id,
                                     RFLAG_E, total_cost, abr->nexthops);
            }
        }
    }

    /* Build temporary LPM trie to resolve non-zero AS-External Forwarding Addresses */
    out.build_lpm_trie();

    /* Stage 3: RFC 2328 Section 16.4 AS-External-LSAs (Type 5, E1 & E2) */
    for (uint32_t i = 0; i < lsdb.cap; i++) {
        if (!lsdb.slots[i].used) continue;
        const ParsedLsa &l = lsdb.slots[i].lsa;
        if (l.hdr.ls_type != LSA_TYPE_AS_EXTERNAL) continue;
        if (l.hdr.adv_router == root_router_id || l.body.external.metric >= OSPF_LS_INFINITY) continue;

        uint32_t base_cost = OSPF_LS_INFINITY;
        NextHopSet base_nhs;

        if (l.body.external.forwarding_addr != 0u) {
            int32_t fi = out.lpm_lookup(l.body.external.forwarding_addr);
            if (fi < 0) continue;
            const FibEntry &fa_route = out.fib[uint32_t(fi)];
            if (fa_route.path_type != RoutePathType::INTRA_AREA &&
                fa_route.path_type != RoutePathType::INTER_AREA) {
                continue;
            }
            base_cost = fa_route.cost;
            base_nhs = fa_route.nexthops;
        } else {
            const BorderRouterEntry *asbr = find_best_br(out.border_routers, l.hdr.adv_router,
                                                         0u, false, RFLAG_E);
            if (!asbr) continue;
            base_cost = asbr->cost;
            base_nhs = asbr->nexthops;
        }

        if (l.body.external.e_bit == 0u) {
            /* Type 1 External (E1) */
            install_or_update_fib(out.fib, l.hdr.link_state_id, l.body.external.network_mask,
                                  RoutePathType::TYPE1_EXT, 0u,
                                  base_cost + l.body.external.metric, 0u, base_nhs);
        } else {
            /* Type 2 External (E2) */
            install_or_update_fib(out.fib, l.hdr.link_state_id, l.body.external.network_mask,
                                  RoutePathType::TYPE2_EXT, 0u,
                                  base_cost, l.body.external.metric, base_nhs);
        }
    }

    /* Count ECMP routes and rebuild final LPM forwarding trie */
    for (uint32_t i = 0; i < out.fib.len; i++) {
        if (out.fib[i].nexthops.count > 1u) out.ecmp_routes_count++;
    }
    out.build_lpm_trie();
}

void SpfResult::build_lpm_trie() {
    lpm_trie.clear();
    lpm_trie.reserve(fib.len * 16u + 32u);
    LpmNode root{ { -1, -1 }, -1 };
    lpm_trie.push_back(root);

    for (uint32_t i = 0; i < fib.len; i++) {
        const FibEntry &e = fib[i];
        int32_t node = 0;
        for (uint8_t b = 0; b < e.plen; b++) {
            uint32_t bit = (e.network >> (31u - b)) & 1u;
            int32_t nxt = lpm_trie[uint32_t(node)].child[bit];
            if (nxt < 0) {
                nxt = int32_t(lpm_trie.len);
                LpmNode nn{ { -1, -1 }, -1 };
                lpm_trie.push_back(nn);
                lpm_trie[uint32_t(node)].child[bit] = nxt;
            }
            node = nxt;
        }
        lpm_trie[uint32_t(node)].fib_idx = int32_t(i);
    }
}

int32_t SpfResult::lpm_lookup(uint32_t dst_ip) const {
    if (lpm_trie.len == 0u) return -1;
    int32_t node = 0;
    int32_t best = lpm_trie[0].fib_idx;
    for (uint8_t b = 0; b < 32u; b++) {
        uint32_t bit = (dst_ip >> (31u - b)) & 1u;
        int32_t nxt = lpm_trie[uint32_t(node)].child[bit];
        if (nxt < 0) break;
        node = nxt;
        if (lpm_trie[uint32_t(node)].fib_idx >= 0) {
            best = lpm_trie[uint32_t(node)].fib_idx;
        }
    }
    return best;
}

uint64_t SpfResult::hash_fib() const {
    /* Order-independent commutative digest over all FIB entries + ECMP next-hops */
    uint64_t sum = 0x517CC1B727220A95uLL;
    uint64_t xsum = 0u;
    for (uint32_t i = 0; i < fib.len; i++) {
        const FibEntry &e = fib[i];
        uint64_t rec[12];
        rec[0] = (uint64_t(e.network) << 32) | e.mask;
        rec[1] = (uint64_t(e.cost) << 32) | e.type2_cost;
        rec[2] = (uint64_t(uint8_t(e.path_type)) << 40) | (uint64_t(e.area_id) << 8) | e.nexthops.count;
        uint32_t n = 3u;
        for (uint8_t h = 0; h < e.nexthops.count && n < 12u; h++) {
            rec[n++] = (uint64_t(e.nexthops.hops[h].out_if_ip) << 32) | e.nexthops.hops[h].gw_ip;
        }
        uint64_t hv = XXH64(rec, n * sizeof(uint64_t), 0x05DF9999uLL);
        sum += hv;
        xsum ^= hv;
    }
    uint64_t fin[4] = { sum, xsum, (uint64_t(fib.len) << 32) | ecmp_routes_count, intra_vertices_settled };
    return XXH64(fin, sizeof(fin), root_router_id);
}

} /* namespace ospf */
