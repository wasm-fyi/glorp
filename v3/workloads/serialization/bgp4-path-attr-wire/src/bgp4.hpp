#ifndef BGP4_HPP
#define BGP4_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" {
void bgp_mm_reset(void);
void bgp_mm_set_attr_spec(int32_t code, int32_t known, int32_t exp_flags, int32_t min_len, int32_t max_len);
int32_t bgp_mm_check_attr(int32_t code, int32_t flags, int32_t len);
int32_t bgp_mm_upsert_route(
    int32_t afi, int32_t plen, const uint8_t *prefix_ptr,
    const uint8_t *nh_ptr, int32_t nh_len, uint64_t as_hash,
    int32_t local_pref, int32_t med, int32_t active);
int32_t bgp_mm_route_count(void);
uint64_t bgp_mm_digest_rib(void);
}

namespace bgp4 {

static constexpr uint8_t FLAG_OPTIONAL  = 0x80u;
static constexpr uint8_t FLAG_TRANS     = 0x40u;
static constexpr uint8_t FLAG_PARTIAL   = 0x20u;
static constexpr uint8_t FLAG_EXTLEN    = 0x10u;

static constexpr uint8_t ATTR_ORIGIN           = 1u;
static constexpr uint8_t ATTR_AS_PATH          = 2u;
static constexpr uint8_t ATTR_NEXT_HOP         = 3u;
static constexpr uint8_t ATTR_MED              = 4u;
static constexpr uint8_t ATTR_LOCAL_PREF       = 5u;
static constexpr uint8_t ATTR_ATOMIC_AGGREGATE = 6u;
static constexpr uint8_t ATTR_AGGREGATOR       = 7u;
static constexpr uint8_t ATTR_COMMUNITIES      = 8u;
static constexpr uint8_t ATTR_ORIGINATOR_ID    = 9u;
static constexpr uint8_t ATTR_CLUSTER_LIST     = 10u;
static constexpr uint8_t ATTR_MP_REACH_NLRI    = 14u;
static constexpr uint8_t ATTR_MP_UNREACH_NLRI  = 15u;
static constexpr uint8_t ATTR_LARGE_COMM       = 32u;

static constexpr uint8_t AS_SET            = 1u;
static constexpr uint8_t AS_SEQUENCE       = 2u;
static constexpr uint8_t AS_CONFED_SEQ     = 3u;
static constexpr uint8_t AS_CONFED_SET     = 4u;

static constexpr uint16_t AFI_IPV6 = 2u;
static constexpr uint8_t SAFI_UNICAST = 1u;

struct PrefixV4 {
    uint8_t plen;
    uint8_t bytes[4];
};

struct PrefixV6 {
    uint8_t plen;
    uint8_t bytes[16];
};

struct AsSegment {
    uint8_t type;
    uint8_t count;
    uint32_t asns[16];
};

struct LargeComm {
    uint32_t global_admin;
    uint32_t local_data1;
    uint32_t local_data2;
};

struct UpdateMessage {
    uint16_t withdrawn_count;
    PrefixV4 withdrawn[16];

    uint16_t nlri_count;
    PrefixV4 nlri[16];

    bool has_origin;
    uint8_t origin;

    bool has_as_path;
    uint8_t as_seg_count;
    AsSegment as_segs[6];

    bool has_next_hop;
    uint8_t next_hop[4];

    bool has_med;
    uint32_t med;

    bool has_local_pref;
    uint32_t local_pref;

    bool atomic_aggregate;

    bool has_aggregator;
    uint32_t agg_asn;
    uint8_t agg_ip[4];

    uint8_t comm_count;
    uint32_t comms[16];

    bool has_originator_id;
    uint8_t originator_id[4];

    uint8_t cluster_count;
    uint32_t clusters[8];

    bool has_mp_reach;
    uint16_t mp_reach_afi;
    uint8_t mp_reach_safi;
    uint8_t mp_nh_len;
    uint8_t mp_nh[32];
    uint16_t mp_reach_count;
    PrefixV6 mp_reach_nlri[16];

    bool has_mp_unreach;
    uint16_t mp_unreach_afi;
    uint8_t mp_unreach_safi;
    uint16_t mp_unreach_count;
    PrefixV6 mp_unreach_nlri[16];

    uint8_t large_comm_count;
    LargeComm large_comms[8];
};

enum Status : int32_t {
    OK = 0,
    ERR_TRUNCATED = -1,
    ERR_BAD_MARKER = -2,
    ERR_BAD_TYPE = -3,
    ERR_BAD_LENGTH = -4,
    ERR_ATTR_FLAGS = -5,
    ERR_DUP_ATTR = -6,
    ERR_MISSING_MANDATORY = -7,
    ERR_BAD_PREFIX = -8,
    ERR_BAD_AS_PATH = -9,
    ERR_BAD_MP = -10
};

void init_attr_spec_table();
size_t encode_update(const UpdateMessage &msg, uint8_t *out, size_t cap);
Status decode_and_validate_update(const uint8_t *wire, size_t len, UpdateMessage &out);
bool messages_equal(const UpdateMessage &a, const UpdateMessage &b);
void apply_to_rib(const UpdateMessage &msg);

} // namespace bgp4

#endif // BGP4_HPP
