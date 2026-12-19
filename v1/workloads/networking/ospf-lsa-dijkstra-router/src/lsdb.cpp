#include "lsdb.hpp"
#include "lsa_codec.hpp"
#include "xxhash.h"

namespace ospf {

static uint64_t hash_key(const LsdbKey &k) {
    return XXH64(&k, sizeof(k), 0x05DF2328uLL);
}

static bool key_eq(const LsdbKey &a, const LsdbKey &b) {
    return a.area_id == b.area_id &&
           a.ls_type == b.ls_type &&
           a.link_state_id == b.link_state_id &&
           a.adv_router == b.adv_router;
}

void Lsdb::init(uint32_t capacity_pow2) {
    cap = capacity_pow2;
    count = 0;
    slots = static_cast<LsdbSlot *>(glorp_calloc(cap, sizeof(LsdbSlot)));
    stat_lsu_rx_ok = 0;
    stat_lsu_rx_bad = 0;
    stat_lsa_new = 0;
    stat_lsa_updated = 0;
    stat_lsa_dup = 0;
    stat_lsa_stale = 0;
    stat_lsa_flushed = 0;
    stat_flood_events = 0;
}

/* RFC 2328 Section 13.1 LSA instance freshness comparison */
int Lsdb::compare_freshness(const LsaHeader &a, const LsaHeader &b) {
    int32_t sa = int32_t(a.ls_seq);
    int32_t sb = int32_t(b.ls_seq);
    if (sa != sb) return (sa > sb) ? 1 : -1;

    if (a.ls_checksum != b.ls_checksum) {
        return (a.ls_checksum > b.ls_checksum) ? 1 : -1;
    }

    bool amax = (a.ls_age >= LSA_MAX_AGE);
    bool bmax = (b.ls_age >= LSA_MAX_AGE);
    if (amax != bmax) return amax ? 1 : -1;

    int32_t diff = int32_t(a.ls_age) - int32_t(b.ls_age);
    if (diff > int32_t(LSA_MAX_AGE_DIFF)) return -1;
    if (diff < -int32_t(LSA_MAX_AGE_DIFF)) return 1;
    return 0;
}

InstallResult Lsdb::install_lsa(const ParsedLsa &lsa) {
    LsdbKey key;
    key.area_id = (lsa.hdr.ls_type == LSA_TYPE_AS_EXTERNAL) ? 0u : lsa.area_id;
    key.link_state_id = lsa.hdr.link_state_id;
    key.adv_router = lsa.hdr.adv_router;
    key.ls_type = lsa.hdr.ls_type;

    uint32_t mask = cap - 1u;
    uint32_t idx = uint32_t(hash_key(key)) & mask;
    uint32_t first_free = cap;

    for (uint32_t probe = 0; probe < cap; probe++) {
        LsdbSlot &s = slots[idx];
        if (!s.used) {
            if (first_free == cap) first_free = idx;
            if (!s.deleted) break;
        } else if (key_eq(s.key, key)) {
            int cmp = compare_freshness(lsa.hdr, s.lsa.hdr);
            if (cmp < 0) {
                stat_lsa_stale++;
                return InstallResult::IGNORED_OLDER;
            }
            if (cmp == 0) {
                stat_lsa_dup++;
                return InstallResult::IGNORED_DUPLICATE;
            }
            s.lsa = lsa;
            stat_flood_events++;
            if (lsa.hdr.ls_age >= LSA_MAX_AGE) {
                s.used = 0u;
                s.deleted = 1u;
                count--;
                stat_lsa_flushed++;
                return InstallResult::FLUSHED_MAXAGE;
            }
            stat_lsa_updated++;
            return InstallResult::UPDATED_NEWER;
        }
        idx = (idx + 1u) & mask;
    }

    if (lsa.hdr.ls_age >= LSA_MAX_AGE) {
        stat_lsa_flushed++;
        return InstallResult::FLUSHED_MAXAGE;
    }

    if (first_free < cap) {
        LsdbSlot &s = slots[first_free];
        s.used = 1u;
        s.deleted = 0u;
        s.key = key;
        s.lsa = lsa;
        count++;
        stat_lsa_new++;
        stat_flood_events++;
    }
    return InstallResult::INSTALLED_NEW;
}

bool Lsdb::ingest_lsu_wire(const uint8_t *pkt, uint16_t len) {
    OspfHeader hdr;
    Vec<ParsedLsa> lsas;
    if (!decode_lsu_packet(pkt, len, hdr, lsas)) {
        stat_lsu_rx_bad++;
        return false;
    }
    stat_lsu_rx_ok++;
    for (uint32_t i = 0; i < lsas.len; i++) {
        install_lsa(lsas[i]);
    }
    return true;
}

uint32_t Lsdb::age_tick(uint16_t delta_sec) {
    uint32_t expired = 0u;
    for (uint32_t i = 0; i < cap; i++) {
        if (!slots[i].used) continue;
        uint32_t next_age = uint32_t(slots[i].lsa.hdr.ls_age) + delta_sec;
        if (next_age >= LSA_MAX_AGE) {
            slots[i].lsa.hdr.ls_age = LSA_MAX_AGE;
            slots[i].used = 0u;
            slots[i].deleted = 1u;
            count--;
            stat_lsa_flushed++;
            expired++;
        } else {
            slots[i].lsa.hdr.ls_age = uint16_t(next_age);
        }
    }
    return expired;
}

const ParsedLsa *Lsdb::find_lsa(uint32_t area_id, uint8_t ls_type, uint32_t ls_id, uint32_t adv_router) const {
    LsdbKey key;
    key.area_id = (ls_type == LSA_TYPE_AS_EXTERNAL) ? 0u : area_id;
    key.link_state_id = ls_id;
    key.adv_router = adv_router;
    key.ls_type = ls_type;

    uint32_t mask = cap - 1u;
    uint32_t idx = uint32_t(hash_key(key)) & mask;
    for (uint32_t probe = 0; probe < cap; probe++) {
        const LsdbSlot &s = slots[idx];
        if (!s.used && !s.deleted) return nullptr;
        if (s.used && key_eq(s.key, key)) return &s.lsa;
        idx = (idx + 1u) & mask;
    }
    return nullptr;
}

const ParsedLsa *Lsdb::find_network_lsa(uint32_t area_id, uint32_t dr_if_ip) const {
    for (uint32_t i = 0; i < cap; i++) {
        if (!slots[i].used) continue;
        const ParsedLsa &l = slots[i].lsa;
        if (l.area_id == area_id && l.hdr.ls_type == LSA_TYPE_NETWORK &&
            l.hdr.link_state_id == dr_if_ip) {
            return &l;
        }
    }
    return nullptr;
}

uint64_t Lsdb::digest_hash() const {
    /* Order-independent XOR/sum accumulator over active LSA headers */
    uint64_t acc = 0x9E3779B97F4A7C15uLL;
    uint64_t xsum = 0u;
    for (uint32_t i = 0; i < cap; i++) {
        if (!slots[i].used) continue;
        const LsaHeader &h = slots[i].lsa.hdr;
        uint64_t item[3];
        item[0] = (uint64_t(slots[i].lsa.area_id) << 32) | (uint64_t(h.ls_type) << 16) | h.ls_checksum;
        item[1] = (uint64_t(h.link_state_id) << 32) | h.adv_router;
        item[2] = (uint64_t(h.ls_seq) << 16) | h.ls_age;
        uint64_t hv = XXH64(item, sizeof(item), 0x2328uLL);
        acc += hv;
        xsum ^= hv;
    }
    uint64_t pair[2] = { acc, xsum ^ count };
    return XXH64(pair, sizeof(pair), 0x05DF0001uLL);
}

} /* namespace ospf */
