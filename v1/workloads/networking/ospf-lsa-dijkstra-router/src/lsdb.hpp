#ifndef OSPF_LSDB_HPP
#define OSPF_LSDB_HPP

#include "ospf_types.hpp"

namespace ospf {

enum class InstallResult : uint8_t {
    INSTALLED_NEW     = 0,
    UPDATED_NEWER     = 1,
    IGNORED_OLDER     = 2,
    IGNORED_DUPLICATE = 3,
    FLUSHED_MAXAGE    = 4
};

struct LsdbKey {
    uint32_t area_id;
    uint32_t link_state_id;
    uint32_t adv_router;
    uint8_t  ls_type;
};

struct LsdbSlot {
    uint8_t   used;
    uint8_t   deleted;
    LsdbKey   key;
    ParsedLsa lsa;
};

struct Lsdb {
    LsdbSlot *slots = nullptr;
    uint32_t  cap   = 0;
    uint32_t  count = 0;

    uint32_t stat_lsu_rx_ok      = 0;
    uint32_t stat_lsu_rx_bad     = 0;
    uint32_t stat_lsa_new        = 0;
    uint32_t stat_lsa_updated    = 0;
    uint32_t stat_lsa_dup        = 0;
    uint32_t stat_lsa_stale      = 0;
    uint32_t stat_lsa_flushed    = 0;
    uint32_t stat_flood_events   = 0;

    void init(uint32_t capacity_pow2);

    /* RFC 2328 Section 13.1: >0 if A is fresher than B, <0 if B fresher, 0 if equal */
    static int compare_freshness(const LsaHeader &a, const LsaHeader &b);

    InstallResult install_lsa(const ParsedLsa &lsa);
    bool ingest_lsu_wire(const uint8_t *pkt, uint16_t len);
    uint32_t age_tick(uint16_t delta_sec);

    const ParsedLsa *find_lsa(uint32_t area_id, uint8_t ls_type, uint32_t ls_id, uint32_t adv_router) const;
    const ParsedLsa *find_network_lsa(uint32_t area_id, uint32_t dr_if_ip) const;
    uint64_t digest_hash() const;
};

} /* namespace ospf */

#endif /* OSPF_LSDB_HPP */
