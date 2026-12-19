#ifndef OSPF_SPF_ENGINE_HPP
#define OSPF_SPF_ENGINE_HPP

#include "lsdb.hpp"

namespace ospf {

struct LpmNode {
    int32_t child[2];
    int32_t fib_idx;
};

struct SpfResult {
    uint32_t               root_router_id = 0;
    Vec<FibEntry>          fib;
    Vec<BorderRouterEntry> border_routers;
    Vec<LpmNode>           lpm_trie;
    uint32_t               intra_vertices_settled = 0;
    uint32_t               ecmp_routes_count      = 0;
    uint32_t               backlink_rejections    = 0;

    void build_lpm_trie();
    int32_t lpm_lookup(uint32_t dst_ip) const;
    uint64_t hash_fib() const;
};

/* Run full RFC 2328 multi-area Intra + Inter-Area Summary + AS-External SPF */
void run_ospf_spf(const Lsdb &lsdb, uint32_t root_router_id, const uint32_t *attached_areas,
                  uint32_t num_areas, SpfResult &out);

} /* namespace ospf */

#endif /* OSPF_SPF_ENGINE_HPP */
