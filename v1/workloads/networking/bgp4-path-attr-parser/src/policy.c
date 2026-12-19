#include "bgp_types.h"
#include <string.h>

bool bgp_as_path_has_loop(const BgpAsPath *p, uint32_t local_asn) {
    for (uint8_t s = 0; s < p->seg_count; s++) {
        const BgpAsSegment *seg = &p->segs[s];
        for (uint8_t k = 0; k < seg->count; k++) {
            if (seg->asns[k] == local_asn) return true;
        }
    }
    return false;
}

/* RFC 4271 Section 9.1.2.2a: AS_SET counts as 1, AS_SEQUENCE counts each AS, CONFED counts as 0 */
uint32_t bgp_as_path_length(const BgpAsPath *p) {
    uint32_t len = 0u;
    for (uint8_t s = 0; s < p->seg_count; s++) {
        uint8_t t = p->segs[s].type;
        if (t == BGP_AS_SEQUENCE) {
            len += p->segs[s].count;
        } else if (t == BGP_AS_SET) {
            len += 1u;
        }
    }
    return len;
}

/* Neighboring AS for RFC 4271 MED comparison */
uint32_t bgp_as_path_first_asn(const BgpAsPath *p) {
    for (uint8_t s = 0; s < p->seg_count; s++) {
        if (p->segs[s].type == BGP_AS_SEQUENCE && p->segs[s].count > 0u) {
            return p->segs[s].asns[0];
        }
        if (p->segs[s].type == BGP_AS_SET) {
            return 0u; /* AS_SET has no deterministic single neighbor AS */
        }
    }
    return 0u;
}

void bgp_as_path_prepend(BgpAsPath *p, uint32_t asn, uint8_t times) {
    for (uint8_t t = 0; t < times; t++) {
        if (p->seg_count > 0u && p->segs[0].type == BGP_AS_SEQUENCE &&
            p->segs[0].count < BGP_MAX_AS_PER_SEG) {
            for (int i = (int)p->segs[0].count; i > 0; i--) {
                p->segs[0].asns[i] = p->segs[0].asns[i - 1];
            }
            p->segs[0].asns[0] = asn;
            p->segs[0].count++;
        } else if (p->seg_count < BGP_MAX_AS_SEGMENTS) {
            for (int s = (int)p->seg_count; s > 0; s--) {
                p->segs[s] = p->segs[s - 1];
            }
            p->segs[0].type = BGP_AS_SEQUENCE;
            p->segs[0].count = 1u;
            p->segs[0].asns[0] = asn;
            p->seg_count++;
        }
    }
}

bool bgp_has_community(const BgpPathAttr *a, uint32_t comm) {
    for (uint8_t i = 0; i < a->comm_count; i++) {
        if (a->communities[i] == comm) return true;
    }
    return false;
}

void bgp_add_community(BgpPathAttr *a, uint32_t comm) {
    if (bgp_has_community(a, comm)) return;
    if (a->comm_count < BGP_MAX_COMMUNITIES) {
        a->communities[a->comm_count++] = comm;
    }
}

bool bgp_cluster_list_has_loop(const BgpPathAttr *a, uint32_t cluster_id) {
    for (uint8_t i = 0; i < a->cluster_count; i++) {
        if (a->clusters[i] == cluster_id) return true;
    }
    return false;
}

/* Reject bogon / martian prefixes */
static bool is_bogon_prefix(BgpPrefix pfx) {
    uint8_t first = (uint8_t)(pfx.addr >> 24);
    uint8_t second = (uint8_t)((pfx.addr >> 16) & 0xFFu);
    if (pfx.len == 0u) return false; /* allow default route */
    if (first == 0u || first == 127u || first >= 224u) return true;
    if (first == 169u && second == 254u) return true;
    if (first == 100u && (second >= 64u && second <= 127u)) return true; /* CGNAT */
    return false;
}

bool bgp_policy_import(const BgpSpeaker *sp, const BgpPeer *peer, BgpPrefix pfx, BgpPathAttr *attr) {
    /* 1. Bogon filter */
    if (is_bogon_prefix(pfx)) return false;

    /* 2. Prefix length filter: /8../24 allowed, plus /32 only if RFC 7999 BLACKHOLE from customer */
    if (pfx.len < 8u) return false;
    if (pfx.len > 24u) {
        if (!(pfx.len == 32u && peer->role == PEER_ROLE_CUSTOMER &&
              bgp_has_community(attr, BGP_COMM_BLACKHOLE))) {
            return false;
        }
    }

    /* 3. RFC 4271 eBGP first-AS check */
    if (peer->is_ebgp) {
        uint32_t first_as = bgp_as_path_first_asn(&attr->as_path);
        if (first_as != peer->peer_asn) return false;
    }

    /* 4. RFC 4271 AS_PATH loop detection & RFC 4456 Route Reflection loop checks */
    if (bgp_as_path_has_loop(&attr->as_path, sp->local_asn)) return false;
    if (!peer->is_ebgp) {
        if (attr->has_originator_id && attr->originator_id == sp->router_id) return false;
        if (bgp_cluster_list_has_loop(attr, sp->cluster_id)) return false;
    }

    /* 5. Role-based LocalPref & Community tagging (Gao-Rexford customer > peer > transit) */
    switch (peer->role) {
        case PEER_ROLE_CUSTOMER:
            attr->has_local_pref = 1u;
            attr->local_pref = bgp_has_community(attr, BGP_COMM_BLACKHOLE) ? 300u : 200u;
            bgp_add_community(attr, BGP_COMM_ROLE_CUSTOMER);
            break;
        case PEER_ROLE_IXP_PEER:
            attr->has_local_pref = 1u;
            attr->local_pref = 150u;
            bgp_add_community(attr, BGP_COMM_ROLE_PEER);
            break;
        case PEER_ROLE_TRANSIT:
            attr->has_local_pref = 1u;
            attr->local_pref = 100u;
            bgp_add_community(attr, BGP_COMM_ROLE_TRANSIT);
            break;
        case PEER_ROLE_RR_CLIENT:
            if (!attr->has_local_pref) {
                attr->has_local_pref = 1u;
                attr->local_pref = 180u;
            }
            break;
    }

    return true;
}

bool bgp_policy_export(const BgpSpeaker *sp, const BgpPeer *src_peer, const BgpPeer *dst_peer,
                       BgpPrefix pfx, BgpPathAttr *attr) {
    /* 1. Never reflect a route back to the peer that sent it */
    if (src_peer == dst_peer) return false;

    /* 2. RFC 1997 well-known community scoping */
    if (bgp_has_community(attr, BGP_COMM_NO_ADVERTISE)) return false;
    if (dst_peer->is_ebgp && bgp_has_community(attr, BGP_COMM_NO_EXPORT)) return false;
    if (dst_peer->is_ebgp && bgp_has_community(attr, BGP_COMM_BLACKHOLE)) return false;

    /* 3. RFC 4456 iBGP Split-Horizon & Route Reflection rules */
    if (!src_peer->is_ebgp && !dst_peer->is_ebgp) {
        /* Reflect only if at least one of src or dst is an RR client */
        if (!src_peer->is_rr_client && !dst_peer->is_rr_client) return false;
    }

    /* 4. Valley-Free Gao-Rexford export policy for eBGP peers & transits */
    if (dst_peer->role == PEER_ROLE_TRANSIT || dst_peer->role == PEER_ROLE_IXP_PEER) {
        /* Only announce customer-learned or RR-client-learned routes to transits/IXP peers */
        bool is_cust = (src_peer->role == PEER_ROLE_CUSTOMER ||
                        src_peer->role == PEER_ROLE_RR_CLIENT ||
                        bgp_has_community(attr, BGP_COMM_ROLE_CUSTOMER));
        if (!is_cust) return false;
        if (pfx.len > 24u) return false;
    }

    /* 5. Attribute mutations on export */
    if (dst_peer->is_ebgp) {
        /* Prepend local ASN (extra prepend if traffic-engineering community is set) */
        uint8_t prepends = bgp_has_community(attr, BGP_COMM_TE_PREPEND_2) ? 3u : 1u;
        bgp_as_path_prepend(&attr->as_path, sp->local_asn, prepends);
        /* Rewrite NEXT_HOP to local speaker IP (use router_id as local interface IP) */
        attr->next_hop = sp->router_id;
        /* Strip non-transitive / iBGP-only attributes on eBGP export */
        attr->has_local_pref = 0u;
        attr->local_pref = 0u;
        attr->has_med = 0u;
        attr->med = 0u;
        attr->has_originator_id = 0u;
        attr->originator_id = 0u;
        attr->cluster_count = 0u;
    } else {
        /* iBGP / Route Reflector export */
        if (!src_peer->is_ebgp) {
            if (!attr->has_originator_id) {
                attr->has_originator_id = 1u;
                attr->originator_id = src_peer->router_id;
            }
            if (attr->cluster_count < BGP_MAX_CLUSTERS) {
                for (int i = (int)attr->cluster_count; i > 0; i--) {
                    attr->clusters[i] = attr->clusters[i - 1];
                }
                attr->clusters[0] = sp->cluster_id;
                attr->cluster_count++;
            }
        } else {
            /* Next-hop-self when injecting eBGP into iBGP */
            attr->next_hop = sp->router_id;
        }
    }

    return true;
}
