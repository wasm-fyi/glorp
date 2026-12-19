#include "bgp_types.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static inline uint64_t hash_prefix(BgpPrefix p) {
    uint64_t k = ((uint64_t)p.addr << 8) | (uint64_t)p.len;
    return XXH64(&k, sizeof(k), 0xB640123456789ABCuLL);
}

static inline uint64_t hash_prefix_peer(BgpPrefix p, uint8_t peer_idx) {
    uint64_t k = ((uint64_t)p.addr << 16) | ((uint64_t)p.len << 8) | (uint64_t)peer_idx;
    return XXH64(&k, sizeof(k), 0x9E3779B97F4A7C15uLL);
}

static inline bool prefix_eq(BgpPrefix a, BgpPrefix b) {
    return a.addr == b.addr && a.len == b.len;
}

static uint64_t hash_attr(const BgpPathAttr *a) {
    /* Canonical hash over every significant field of BgpPathAttr */
    return XXH64(a, sizeof(*a), 0x517CC1B727220A95uLL);
}

void bgp_speaker_init(BgpSpeaker *sp, uint32_t local_asn, uint32_t router_id, uint32_t cluster_id) {
    memset(sp, 0, sizeof(*sp));
    sp->local_asn = local_asn;
    sp->router_id = router_id;
    sp->cluster_id = cluster_id;
    sp->next_seq = 1u;

    sp->attr_pool.cap = 4096u;
    sp->attr_pool.slots = (BgpAttrSlot *)glorp_calloc(sp->attr_pool.cap, sizeof(BgpAttrSlot));

    sp->adj_in_cap = 8192u;
    sp->adj_in = (BgpAdjInEntry *)glorp_calloc(sp->adj_in_cap, sizeof(BgpAdjInEntry));

    sp->loc_rib_cap = 2048u;
    sp->loc_rib = (BgpLocRibEntry *)glorp_calloc(sp->loc_rib_cap, sizeof(BgpLocRibEntry));

    sp->adj_out_cap = 16384u;
    sp->adj_out = (BgpAdjOutEntry *)glorp_calloc(sp->adj_out_cap, sizeof(BgpAdjOutEntry));

    sp->trie_cap = 16384u;
    sp->trie = (BgpTrieNode *)glorp_calloc(sp->trie_cap, sizeof(BgpTrieNode));
}

void bgp_igp_set(BgpSpeaker *sp, uint32_t next_hop, uint32_t metric, bool reachable) {
    for (uint32_t i = 0; i < sp->igp_count; i++) {
        if (sp->igp[i].next_hop == next_hop) {
            sp->igp[i].metric = metric;
            sp->igp[i].reachable = reachable ? 1u : 0u;
            return;
        }
    }
    if (sp->igp_count < BGP_MAX_IGP_NEXTHOPS) {
        sp->igp[sp->igp_count].next_hop = next_hop;
        sp->igp[sp->igp_count].metric = metric;
        sp->igp[sp->igp_count].reachable = reachable ? 1u : 0u;
        sp->igp_count++;
    }
}

bool bgp_igp_lookup(const BgpSpeaker *sp, uint32_t next_hop, uint32_t *out_metric) {
    for (uint32_t i = 0; i < sp->igp_count; i++) {
        if (sp->igp[i].next_hop == next_hop) {
            if (!sp->igp[i].reachable) return false;
            if (out_metric) *out_metric = sp->igp[i].metric;
            return true;
        }
    }
    return false;
}

uint32_t bgp_attr_intern(BgpAttrPool *pool, const BgpPathAttr *attr) {
    BgpPathAttr canon;
    memset(&canon, 0, sizeof(canon));
    canon = *attr;
    /* Zero unused tail slots for canonical XXH64 comparison */
    for (uint8_t s = canon.as_path.seg_count; s < BGP_MAX_AS_SEGMENTS; s++) {
        memset(&canon.as_path.segs[s], 0, sizeof(BgpAsSegment));
    }
    for (uint8_t s = 0; s < canon.as_path.seg_count; s++) {
        for (uint8_t k = canon.as_path.segs[s].count; k < BGP_MAX_AS_PER_SEG; k++) {
            canon.as_path.segs[s].asns[k] = 0u;
        }
    }
    for (uint8_t c = canon.comm_count; c < BGP_MAX_COMMUNITIES; c++) canon.communities[c] = 0u;
    for (uint8_t c = canon.cluster_count; c < BGP_MAX_CLUSTERS; c++) canon.clusters[c] = 0u;

    uint64_t h = hash_attr(&canon);
    uint32_t mask = pool->cap - 1u;
    uint32_t idx = (uint32_t)h & mask;
    for (uint32_t probe = 0; probe < pool->cap; probe++) {
        BgpAttrSlot *slot = &pool->slots[idx];
        if (!slot->used) {
            slot->used = 1u;
            slot->hash = h;
            slot->refcount = 1u;
            slot->attr = canon;
            pool->count++;
            return idx;
        }
        if (slot->hash == h && memcmp(&slot->attr, &canon, sizeof(canon)) == 0) {
            slot->refcount++;
            return idx;
        }
        idx = (idx + 1u) & mask;
    }
    return 0u;
}

static void adj_in_insert(BgpSpeaker *sp, uint32_t peer_idx, BgpPrefix pfx, uint32_t attr_id, uint32_t igp_metric) {
    uint32_t mask = sp->adj_in_cap - 1u;
    uint32_t idx = (uint32_t)hash_prefix_peer(pfx, (uint8_t)peer_idx) & mask;
    uint32_t first_free = sp->adj_in_cap;
    for (uint32_t probe = 0; probe < sp->adj_in_cap; probe++) {
        BgpAdjInEntry *e = &sp->adj_in[idx];
        if (!e->active) {
            if (first_free == sp->adj_in_cap) first_free = idx;
            /* Since we never tombstone-break, stop at truly empty prefix==0 && attr_id==0 */
            if (e->seq_num == 0u) break;
        } else if (e->peer_idx == peer_idx && prefix_eq(e->prefix, pfx)) {
            e->attr_id = attr_id;
            e->igp_metric = igp_metric;
            e->seq_num = sp->next_seq++;
            return;
        }
        idx = (idx + 1u) & mask;
    }
    if (first_free < sp->adj_in_cap) {
        BgpAdjInEntry *e = &sp->adj_in[first_free];
        e->prefix = pfx;
        e->attr_id = attr_id;
        e->igp_metric = igp_metric;
        e->seq_num = sp->next_seq++;
        e->peer_idx = (uint8_t)peer_idx;
        e->active = 1u;
        e->origin_local = 0u;
        sp->adj_in_count++;
        sp->peers[peer_idx].routes_in++;
    }
}

static void adj_in_withdraw(BgpSpeaker *sp, uint32_t peer_idx, BgpPrefix pfx) {
    uint32_t mask = sp->adj_in_cap - 1u;
    uint32_t idx = (uint32_t)hash_prefix_peer(pfx, (uint8_t)peer_idx) & mask;
    for (uint32_t probe = 0; probe < sp->adj_in_cap; probe++) {
        BgpAdjInEntry *e = &sp->adj_in[idx];
        if (!e->active && e->seq_num == 0u) return;
        if (e->active && e->peer_idx == peer_idx && prefix_eq(e->prefix, pfx)) {
            e->active = 0u;
            sp->adj_in_count--;
            if (sp->peers[peer_idx].routes_in > 0u) sp->peers[peer_idx].routes_in--;
            return;
        }
        idx = (idx + 1u) & mask;
    }
}

void bgp_adj_in_purge_peer(BgpSpeaker *sp, uint32_t peer_idx) {
    for (uint32_t i = 0; i < sp->adj_in_cap; i++) {
        if (sp->adj_in[i].active && sp->adj_in[i].peer_idx == peer_idx) {
            sp->adj_in[i].active = 0u;
            sp->adj_in_count--;
        }
    }
    sp->peers[peer_idx].routes_in = 0u;
}

void bgp_adj_in_process_update(BgpSpeaker *sp, uint32_t peer_idx, const BgpUpdateMsg *upd) {
    BgpPeer *peer = &sp->peers[peer_idx];
    for (uint16_t i = 0; i < upd->withdrawn_count; i++) {
        adj_in_withdraw(sp, peer_idx, upd->withdrawn[i]);
    }
    if (upd->nlri_count == 0u) return;

    /* Check AS_PATH loop early for stats */
    if (bgp_as_path_has_loop(&upd->attr.as_path, sp->local_asn)) {
        peer->loops_rejected += upd->nlri_count;
        return;
    }
    if (!peer->is_ebgp && bgp_cluster_list_has_loop(&upd->attr, sp->cluster_id)) {
        peer->loops_rejected += upd->nlri_count;
        return;
    }

    /* Check NEXT_HOP reachability via IGP table */
    uint32_t igp_metric = 0u;
    if (!bgp_igp_lookup(sp, upd->attr.next_hop, &igp_metric)) {
        peer->policy_rejected += upd->nlri_count;
        return;
    }

    for (uint16_t i = 0; i < upd->nlri_count; i++) {
        BgpPathAttr mutated = upd->attr;
        if (!bgp_policy_import(sp, peer, upd->nlri[i], &mutated)) {
            peer->policy_rejected++;
            continue;
        }
        uint32_t attr_id = bgp_attr_intern(&sp->attr_pool, &mutated);
        adj_in_insert(sp, peer_idx, upd->nlri[i], attr_id, igp_metric);
    }
}

/*
 * RFC 4271 Section 9.1.2.2 Best-Path comparator.
 * Returns < 0 if candidate A is strictly preferred over B, > 0 if B preferred, 0 if tie.
 */
static int compare_paths(const BgpSpeaker *sp, const BgpAdjInEntry *a, const BgpAdjInEntry *b, bool compare_med) {
    const BgpPathAttr *pa = &sp->attr_pool.slots[a->attr_id].attr;
    const BgpPathAttr *pb = &sp->attr_pool.slots[b->attr_id].attr;
    const BgpPeer *peera = &sp->peers[a->peer_idx];
    const BgpPeer *peerb = &sp->peers[b->peer_idx];

    /* 1. Highest LOCAL_PREF */
    uint32_t lpa = pa->has_local_pref ? pa->local_pref : 100u;
    uint32_t lpb = pb->has_local_pref ? pb->local_pref : 100u;
    if (lpa != lpb) return (lpa > lpb) ? -1 : 1;

    /* 2. Locally originated > learned */
    if (a->origin_local != b->origin_local) return a->origin_local ? -1 : 1;

    /* 3. Shortest AS_PATH */
    uint32_t asla = bgp_as_path_length(&pa->as_path);
    uint32_t aslb = bgp_as_path_length(&pb->as_path);
    if (asla != aslb) return (asla < aslb) ? -1 : 1;

    /* 4. Lowest ORIGIN (IGP < EGP < INCOMPLETE) */
    if (pa->origin != pb->origin) return (pa->origin < pb->origin) ? -1 : 1;

    /* 5. Lowest MED (RFC 4271: when from same neighboring AS, or deterministic MED stage) */
    if (compare_med) {
        uint32_t ma = pa->has_med ? pa->med : 0u;
        uint32_t mb = pb->has_med ? pb->med : 0u;
        if (ma != mb) return (ma < mb) ? -1 : 1;
    }

    /* 6. eBGP preferred over iBGP */
    if (peera->is_ebgp != peerb->is_ebgp) return peera->is_ebgp ? -1 : 1;

    /* 7. Lowest IGP metric to NEXT_HOP */
    if (a->igp_metric != b->igp_metric) return (a->igp_metric < b->igp_metric) ? -1 : 1;

    /* 8. Shortest CLUSTER_LIST (RFC 4456) */
    if (pa->cluster_count != pb->cluster_count) return (pa->cluster_count < pb->cluster_count) ? -1 : 1;

    /* 9. Lowest ORIGINATOR_ID / BGP Router-ID */
    uint32_t ida = pa->has_originator_id ? pa->originator_id : peera->router_id;
    uint32_t idb = pb->has_originator_id ? pb->originator_id : peerb->router_id;
    if (ida != idb) return (ida < idb) ? -1 : 1;

    /* 10. Lowest Peer IP address */
    if (peera->peer_ip != peerb->peer_ip) return (peera->peer_ip < peerb->peer_ip) ? -1 : 1;

    return 0;
}

static bool ecmp_equal(const BgpSpeaker *sp, const BgpAdjInEntry *a, const BgpAdjInEntry *b) {
    const BgpPathAttr *pa = &sp->attr_pool.slots[a->attr_id].attr;
    const BgpPathAttr *pb = &sp->attr_pool.slots[b->attr_id].attr;
    const BgpPeer *peera = &sp->peers[a->peer_idx];
    const BgpPeer *peerb = &sp->peers[b->peer_idx];
    uint32_t lpa = pa->has_local_pref ? pa->local_pref : 100u;
    uint32_t lpb = pb->has_local_pref ? pb->local_pref : 100u;
    uint32_t ma = pa->has_med ? pa->med : 0u;
    uint32_t mb = pb->has_med ? pb->med : 0u;
    return lpa == lpb &&
           bgp_as_path_length(&pa->as_path) == bgp_as_path_length(&pb->as_path) &&
           pa->origin == pb->origin &&
           ma == mb &&
           peera->is_ebgp == peerb->is_ebgp &&
           a->igp_metric == b->igp_metric;
}

static uint32_t loc_rib_find_or_alloc(BgpSpeaker *sp, BgpPrefix pfx) {
    uint32_t mask = sp->loc_rib_cap - 1u;
    uint32_t idx = (uint32_t)hash_prefix(pfx) & mask;
    for (uint32_t probe = 0; probe < sp->loc_rib_cap; probe++) {
        BgpLocRibEntry *e = &sp->loc_rib[idx];
        if (!e->active) {
            e->prefix = pfx;
            e->active = 1u;
            sp->loc_rib_count++;
            return idx;
        }
        if (prefix_eq(e->prefix, pfx)) return idx;
        idx = (idx + 1u) & mask;
    }
    return 0u;
}

/*
 * Full Deterministic-MED + RFC 4271 Best-Path Decision over all Adj-RIB-In entries.
 */
void bgp_recompute_loc_rib(BgpSpeaker *sp) {
    memset(sp->loc_rib, 0, sp->loc_rib_cap * sizeof(BgpLocRibEntry));
    sp->loc_rib_count = 0u;

    /* Collect distinct prefixes in Loc-RIB first */
    for (uint32_t i = 0; i < sp->adj_in_cap; i++) {
        if (!sp->adj_in[i].active) continue;
        loc_rib_find_or_alloc(sp, sp->adj_in[i].prefix);
    }

    /* Group candidates per prefix using deterministic MED across neighbor AS groups */
    const BgpAdjInEntry *cands[BGP_MAX_PEERS];
    const BgpAdjInEntry *as_winners[BGP_MAX_PEERS];
    uint32_t group_asns[BGP_MAX_PEERS];

    for (uint32_t li = 0; li < sp->loc_rib_cap; li++) {
        BgpLocRibEntry *le = &sp->loc_rib[li];
        if (!le->active) continue;

        /* Gather all active Adj-RIB-In routes for le->prefix across all peers */
        uint32_t ccount = 0u;
        for (uint32_t pi = 0; pi < sp->peer_count; pi++) {
            if (sp->peers[pi].state != BGP_FSM_ESTABLISHED) continue;
            uint32_t mask = sp->adj_in_cap - 1u;
            uint32_t idx = (uint32_t)hash_prefix_peer(le->prefix, (uint8_t)pi) & mask;
            for (uint32_t probe = 0; probe < sp->adj_in_cap; probe++) {
                const BgpAdjInEntry *ae = &sp->adj_in[idx];
                if (!ae->active && ae->seq_num == 0u) break;
                if (ae->active && ae->peer_idx == pi && prefix_eq(ae->prefix, le->prefix)) {
                    cands[ccount++] = ae;
                    break;
                }
                idx = (idx + 1u) & mask;
            }
        }
        if (ccount == 0u) {
            le->active = 0u;
            sp->loc_rib_count--;
            continue;
        }
        le->candidates_eval = ccount;

        /* Stage 1: Deterministic MED — select best route within each neighboring AS */
        uint32_t gcount = 0u;
        for (uint32_t c = 0; c < ccount; c++) {
            uint32_t nas = bgp_as_path_first_asn(&sp->attr_pool.slots[cands[c]->attr_id].attr.as_path);
            uint32_t g = 0u;
            for (; g < gcount; g++) {
                if (group_asns[g] == nas) break;
            }
            if (g == gcount) {
                group_asns[gcount] = nas;
                as_winners[gcount] = cands[c];
                gcount++;
            } else if (compare_paths(sp, cands[c], as_winners[g], true) < 0) {
                as_winners[g] = cands[c];
            }
        }

        /* Stage 2: Select overall best across neighbor AS winners (MED not compared across different ASes) */
        const BgpAdjInEntry *best = as_winners[0];
        for (uint32_t g = 1; g < gcount; g++) {
            if (compare_paths(sp, as_winners[g], best, false) < 0) {
                best = as_winners[g];
            }
        }

        le->best_peer = best->peer_idx;
        le->best_attr_id = best->attr_id;
        le->best_igp_metric = best->igp_metric;

        /* Stage 3: Collect ECMP multipath next-hops */
        le->ecmp_count = 0u;
        le->ecmp_peers[le->ecmp_count++] = best->peer_idx;
        for (uint32_t c = 0; c < ccount && le->ecmp_count < BGP_MAX_ECMP; c++) {
            if (cands[c]->peer_idx == best->peer_idx) continue;
            if (ecmp_equal(sp, cands[c], best)) {
                le->ecmp_peers[le->ecmp_count++] = cands[c]->peer_idx;
            }
        }
    }
}

static BgpAdjOutEntry *adj_out_find_or_alloc(BgpSpeaker *sp, uint32_t peer_idx, BgpPrefix pfx, bool *is_new) {
    uint32_t mask = sp->adj_out_cap - 1u;
    uint32_t idx = (uint32_t)hash_prefix_peer(pfx, (uint8_t)peer_idx) & mask;
    uint32_t first_free = sp->adj_out_cap;
    for (uint32_t probe = 0; probe < sp->adj_out_cap; probe++) {
        BgpAdjOutEntry *e = &sp->adj_out[idx];
        if (!e->active && !e->withdrawn) {
            if (first_free == sp->adj_out_cap) first_free = idx;
            if (e->prefix.addr == 0u && e->prefix.len == 0u) break;
        } else if (e->peer_idx == peer_idx && prefix_eq(e->prefix, pfx)) {
            *is_new = false;
            return e;
        }
        idx = (idx + 1u) & mask;
    }
    if (first_free < sp->adj_out_cap) {
        *is_new = true;
        return &sp->adj_out[first_free];
    }
    return NULL;
}

void bgp_recompute_adj_out(BgpSpeaker *sp) {
    /* Mark all currently active Adj-RIB-Out entries as candidates for withdrawal */
    for (uint32_t i = 0; i < sp->adj_out_cap; i++) {
        if (sp->adj_out[i].active) {
            sp->adj_out[i].withdrawn = 1u;
        }
    }

    for (uint32_t pi = 0; pi < sp->peer_count; pi++) {
        sp->peers[pi].routes_out = 0u;
    }

    for (uint32_t li = 0; li < sp->loc_rib_cap; li++) {
        const BgpLocRibEntry *le = &sp->loc_rib[li];
        if (!le->active) continue;

        const BgpPeer *src_peer = &sp->peers[le->best_peer];
        const BgpPathAttr *base_attr = &sp->attr_pool.slots[le->best_attr_id].attr;

        for (uint32_t dpi = 0; dpi < sp->peer_count; dpi++) {
            BgpPeer *dst_peer = &sp->peers[dpi];
            if (dst_peer->state != BGP_FSM_ESTABLISHED) continue;

            BgpPathAttr out_attr = *base_attr;
            if (!bgp_policy_export(sp, src_peer, dst_peer, le->prefix, &out_attr)) {
                continue;
            }
            uint32_t out_attr_id = bgp_attr_intern(&sp->attr_pool, &out_attr);
            bool is_new = false;
            BgpAdjOutEntry *oe = adj_out_find_or_alloc(sp, dpi, le->prefix, &is_new);
            if (!oe) continue;

            if (is_new || !oe->active || oe->attr_id != out_attr_id) {
                oe->prefix = le->prefix;
                oe->peer_idx = (uint8_t)dpi;
                oe->attr_id = out_attr_id;
                oe->active = 1u;
                oe->dirty = 1u;
                oe->withdrawn = 0u;
                if (is_new) sp->adj_out_count++;
            } else {
                oe->withdrawn = 0u;
            }
            dst_peer->routes_out++;
        }
    }

    /* Finalize entries that are no longer exported */
    for (uint32_t i = 0; i < sp->adj_out_cap; i++) {
        if (sp->adj_out[i].active && sp->adj_out[i].withdrawn) {
            sp->adj_out[i].active = 0u;
            sp->adj_out[i].dirty = 1u;
        }
    }
}

/*
 * Emit real RFC 4271 UPDATE wire frames for every dirty Adj-RIB-Out delta,
 * packing prefixes that share the same attr_id, and loopback-verify every wire frame!
 */
uint32_t bgp_emit_and_verify_adj_out(BgpSpeaker *sp, uint64_t *wire_hash_acc) {
    uint8_t wire[BGP_MAX_MSG_LEN];
    BgpUpdateMsg upd;
    BgpUpdateMsg decoded;
    BgpNotifyMsg err;
    uint32_t msgs_emitted = 0u;

    for (uint32_t pi = 0; pi < sp->peer_count; pi++) {
        BgpPeer *peer = &sp->peers[pi];
        if (peer->state != BGP_FSM_ESTABLISHED) continue;

        /* 1. Emit packed Withdrawals for this peer */
        memset(&upd, 0, sizeof(upd));
        for (uint32_t i = 0; i < sp->adj_out_cap; i++) {
            BgpAdjOutEntry *oe = &sp->adj_out[i];
            if (oe->peer_idx == pi && oe->dirty && oe->withdrawn) {
                upd.withdrawn[upd.withdrawn_count++] = oe->prefix;
                oe->dirty = 0u;
                oe->withdrawn = 0u;
                if (upd.withdrawn_count == BGP_MAX_NLRI_PER_MSG) {
                    uint16_t n = bgp_encode_update(wire, sizeof(wire), &upd, peer->use_4byte_as != 0u);
                    if (n > 0u) {
                        sp->total_wire_bytes_tx += n;
                        peer->update_tx++;
                        msgs_emitted++;
                        *wire_hash_acc = XXH64(wire, n, *wire_hash_acc);
                        uint8_t mt = 0u; uint16_t ml = 0u;
                        if (bgp_decode_header(wire, n, &mt, &ml, &err) &&
                            bgp_decode_update(wire, ml, peer->use_4byte_as != 0u, &decoded, &err) &&
                            decoded.withdrawn_count == upd.withdrawn_count) {
                            sp->total_loopback_ok++;
                        } else {
                            sp->total_loopback_fail++;
                        }
                    }
                    upd.withdrawn_count = 0u;
                }
            }
        }
        if (upd.withdrawn_count > 0u) {
            uint16_t n = bgp_encode_update(wire, sizeof(wire), &upd, peer->use_4byte_as != 0u);
            if (n > 0u) {
                sp->total_wire_bytes_tx += n;
                peer->update_tx++;
                msgs_emitted++;
                *wire_hash_acc = XXH64(wire, n, *wire_hash_acc);
                uint8_t mt = 0u; uint16_t ml = 0u;
                if (bgp_decode_header(wire, n, &mt, &ml, &err) &&
                    bgp_decode_update(wire, ml, peer->use_4byte_as != 0u, &decoded, &err) &&
                    decoded.withdrawn_count == upd.withdrawn_count) {
                    sp->total_loopback_ok++;
                } else {
                    sp->total_loopback_fail++;
                }
            }
        }

        /* 2. Emit packed Announcements grouped by identical attr_id */
        for (uint32_t i = 0; i < sp->adj_out_cap; i++) {
            BgpAdjOutEntry *seed = &sp->adj_out[i];
            if (!(seed->peer_idx == pi && seed->active && seed->dirty)) continue;

            uint32_t target_attr = seed->attr_id;
            memset(&upd, 0, sizeof(upd));
            upd.has_attrs = 1u;
            upd.attr = sp->attr_pool.slots[target_attr].attr;

            for (uint32_t j = i; j < sp->adj_out_cap && upd.nlri_count < 32u; j++) {
                BgpAdjOutEntry *oe = &sp->adj_out[j];
                if (oe->peer_idx == pi && oe->active && oe->dirty && oe->attr_id == target_attr) {
                    upd.nlri[upd.nlri_count++] = oe->prefix;
                    oe->dirty = 0u;
                }
            }

            uint16_t n = bgp_encode_update(wire, sizeof(wire), &upd, peer->use_4byte_as != 0u);
            if (n > 0u) {
                sp->total_wire_bytes_tx += n;
                peer->update_tx++;
                msgs_emitted++;
                *wire_hash_acc = XXH64(wire, n, *wire_hash_acc);
                uint8_t mt = 0u; uint16_t ml = 0u;
                if (bgp_decode_header(wire, n, &mt, &ml, &err) &&
                    bgp_decode_update(wire, ml, peer->use_4byte_as != 0u, &decoded, &err) &&
                    decoded.nlri_count == upd.nlri_count &&
                    decoded.attr.origin == upd.attr.origin &&
                    decoded.attr.next_hop == upd.attr.next_hop) {
                    sp->total_loopback_ok++;
                } else {
                    sp->total_loopback_fail++;
                }
            }
        }
    }
    return msgs_emitted;
}

void bgp_build_lpm_trie(BgpSpeaker *sp) {
    sp->trie_count = 1u;
    sp->trie[0].child[0] = -1;
    sp->trie[0].child[1] = -1;
    sp->trie[0].loc_rib_idx = -1;

    for (uint32_t li = 0; li < sp->loc_rib_cap; li++) {
        const BgpLocRibEntry *le = &sp->loc_rib[li];
        if (!le->active) continue;

        int32_t node = 0;
        for (uint8_t b = 0; b < le->prefix.len; b++) {
            uint32_t bit = (le->prefix.addr >> (31u - b)) & 1u;
            int32_t nxt = sp->trie[node].child[bit];
            if (nxt < 0) {
                if (sp->trie_count >= sp->trie_cap) break;
                nxt = (int32_t)sp->trie_count++;
                sp->trie[nxt].child[0] = -1;
                sp->trie[nxt].child[1] = -1;
                sp->trie[nxt].loc_rib_idx = -1;
                sp->trie[node].child[bit] = nxt;
            }
            node = nxt;
        }
        sp->trie[node].loc_rib_idx = (int32_t)li;
    }
}

int32_t bgp_lpm_lookup(const BgpSpeaker *sp, uint32_t ip) {
    int32_t node = 0;
    int32_t best = sp->trie[0].loc_rib_idx;
    for (uint8_t b = 0; b < 32u; b++) {
        uint32_t bit = (ip >> (31u - b)) & 1u;
        int32_t nxt = sp->trie[node].child[bit];
        if (nxt < 0) break;
        node = nxt;
        if (sp->trie[node].loc_rib_idx >= 0) {
            best = sp->trie[node].loc_rib_idx;
        }
    }
    return best;
}
