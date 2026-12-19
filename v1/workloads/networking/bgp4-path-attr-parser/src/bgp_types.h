#ifndef BGP_TYPES_H
#define BGP_TYPES_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

/* RFC 4271 BGP-4 Protocol Constants */
#define BGP_HEADER_LEN          19u
#define BGP_MAX_MSG_LEN         4096u
#define BGP_VERSION_4           4u
#define BGP_AS_TRANS            23456u

/* Message Types */
#define BGP_MSG_OPEN            1u
#define BGP_MSG_UPDATE          2u
#define BGP_MSG_NOTIFICATION    3u
#define BGP_MSG_KEEPALIVE       4u
#define BGP_MSG_ROUTE_REFRESH   5u

/* OPEN Optional Parameter & Capability Codes */
#define BGP_OPT_CAPABILITY      2u
#define BGP_CAP_MP_EXT          1u
#define BGP_CAP_ROUTE_REFRESH   2u
#define BGP_CAP_GRACEFUL_RESTART 64u
#define BGP_CAP_FOUR_OCTET_AS   65u
#define BGP_CAP_ADD_PATH        69u

/* Path Attribute Flags */
#define BGP_ATTR_FLAG_OPTIONAL  0x80u
#define BGP_ATTR_FLAG_TRANS     0x40u
#define BGP_ATTR_FLAG_PARTIAL   0x20u
#define BGP_ATTR_FLAG_EXTLEN    0x10u

/* Path Attribute Type Codes */
#define BGP_ATTR_ORIGIN           1u
#define BGP_ATTR_AS_PATH          2u
#define BGP_ATTR_NEXT_HOP         3u
#define BGP_ATTR_MULTI_EXIT_DISC  4u
#define BGP_ATTR_LOCAL_PREF       5u
#define BGP_ATTR_ATOMIC_AGGREGATE 6u
#define BGP_ATTR_AGGREGATOR       7u
#define BGP_ATTR_COMMUNITIES      8u
#define BGP_ATTR_ORIGINATOR_ID    9u
#define BGP_ATTR_CLUSTER_LIST     10u
#define BGP_ATTR_LARGE_COMM       32u

/* ORIGIN values */
#define BGP_ORIGIN_IGP          0u
#define BGP_ORIGIN_EGP          1u
#define BGP_ORIGIN_INCOMPLETE   2u

/* AS_PATH Segment Types */
#define BGP_AS_SET              1u
#define BGP_AS_SEQUENCE         2u
#define BGP_AS_CONFED_SEQUENCE  3u
#define BGP_AS_CONFED_SET       4u

/* Well-Known Communities (RFC 1997 / RFC 7999) */
#define BGP_COMM_NO_EXPORT          0xFFFFFF01u
#define BGP_COMM_NO_ADVERTISE       0xFFFFFF02u
#define BGP_COMM_NO_EXPORT_SUBCONF  0xFFFFFF03u
#define BGP_COMM_BLACKHOLE          0xFFFF029Au /* 65535:666 */

/* Internal Policy Communities (AS 64512) */
#define BGP_COMM_ROLE_CUSTOMER      ((64512u << 16) | 100u)
#define BGP_COMM_ROLE_PEER          ((64512u << 16) | 200u)
#define BGP_COMM_ROLE_TRANSIT       ((64512u << 16) | 300u)
#define BGP_COMM_TE_PREPEND_2       ((64512u << 16) | 902u)

/* NOTIFICATION Error Codes (RFC 4271 Section 4.5) */
#define BGP_ERR_HEADER          1u
#define BGP_ERR_OPEN            2u
#define BGP_ERR_UPDATE          3u
#define BGP_ERR_HOLD_TIMER      4u
#define BGP_ERR_FSM             5u
#define BGP_ERR_CEASE           6u

/* UPDATE Error Subcodes */
#define BGP_SUBERR_MALFORMED_ATTR_LIST 1u
#define BGP_SUBERR_UNREC_WELL_KNOWN    2u
#define BGP_SUBERR_MISSING_WELL_KNOWN  3u
#define BGP_SUBERR_ATTR_FLAGS          4u
#define BGP_SUBERR_ATTR_LENGTH         5u
#define BGP_SUBERR_INVALID_ORIGIN      6u
#define BGP_SUBERR_INVALID_NEXT_HOP    8u
#define BGP_SUBERR_OPT_ATTR_ERROR      9u
#define BGP_SUBERR_INVALID_NETWORK     10u
#define BGP_SUBERR_MALFORMED_AS_PATH   11u

/* Limits */
#define BGP_MAX_PEERS           16u
#define BGP_MAX_AS_SEGMENTS     6u
#define BGP_MAX_AS_PER_SEG      16u
#define BGP_MAX_COMMUNITIES     12u
#define BGP_MAX_CLUSTERS        8u
#define BGP_MAX_NLRI_PER_MSG    64u
#define BGP_MAX_IGP_NEXTHOPS    64u

typedef enum {
    BGP_FSM_IDLE        = 0,
    BGP_FSM_CONNECT     = 1,
    BGP_FSM_ACTIVE      = 2,
    BGP_FSM_OPENSENT    = 3,
    BGP_FSM_OPENCONFIRM = 4,
    BGP_FSM_ESTABLISHED = 5
} BgpFsmState;

typedef enum {
    BGP_EVT_MANUAL_START        = 1,
    BGP_EVT_MANUAL_STOP         = 2,
    BGP_EVT_TCP_CR_ACKED        = 16,
    BGP_EVT_TCP_CONN_FAIL       = 18,
    BGP_EVT_OPEN_MSG            = 19,
    BGP_EVT_KEEPALIVE_MSG       = 26,
    BGP_EVT_UPDATE_MSG          = 27,
    BGP_EVT_NOTIFICATION_MSG    = 25,
    BGP_EVT_HOLD_TIMER_EXPIRES  = 10
} BgpFsmEvent;

typedef enum {
    PEER_ROLE_TRANSIT   = 0,
    PEER_ROLE_IXP_PEER  = 1,
    PEER_ROLE_CUSTOMER  = 2,
    PEER_ROLE_RR_CLIENT = 3
} BgpPeerRole;

typedef struct {
    uint32_t addr;      /* host byte order, masked by prefix_len */
    uint8_t  len;       /* 0..32 */
} BgpPrefix;

typedef struct {
    uint8_t  type;      /* BGP_AS_SET or BGP_AS_SEQUENCE */
    uint8_t  count;
    uint32_t asns[BGP_MAX_AS_PER_SEG];
} BgpAsSegment;

typedef struct {
    uint8_t      seg_count;
    BgpAsSegment segs[BGP_MAX_AS_SEGMENTS];
} BgpAsPath;

typedef struct {
    uint8_t   origin;
    uint8_t   has_med;
    uint8_t   has_local_pref;
    uint8_t   atomic_aggregate;
    uint8_t   has_aggregator;
    uint8_t   has_originator_id;
    uint8_t   unknown_opt_trans_count;
    uint8_t   comm_count;
    uint8_t   cluster_count;
    uint8_t   _pad[3];
    uint32_t  next_hop;
    uint32_t  med;
    uint32_t  local_pref;
    uint32_t  aggregator_as;
    uint32_t  aggregator_ip;
    uint32_t  originator_id;
    uint32_t  unknown_opt_trans_hash;
    uint32_t  communities[BGP_MAX_COMMUNITIES];
    uint32_t  clusters[BGP_MAX_CLUSTERS];
    BgpAsPath as_path;
} BgpPathAttr;

typedef struct {
    uint8_t  version;
    uint16_t my_as_16;
    uint16_t hold_time;
    uint32_t bgp_id;
    uint32_t asn_4byte;
    uint8_t  cap_mp_ipv4;
    uint8_t  cap_mp_ipv6;
    uint8_t  cap_route_refresh;
    uint8_t  cap_4byte_as;
    uint8_t  cap_graceful_restart;
    uint8_t  cap_add_path;
} BgpOpenMsg;

typedef struct {
    uint16_t    withdrawn_count;
    BgpPrefix   withdrawn[BGP_MAX_NLRI_PER_MSG];
    uint16_t    nlri_count;
    BgpPrefix   nlri[BGP_MAX_NLRI_PER_MSG];
    uint8_t     has_attrs;
    BgpPathAttr attr;
} BgpUpdateMsg;

typedef struct {
    uint8_t err_code;
    uint8_t err_subcode;
    uint8_t data_len;
    uint8_t data[16];
} BgpNotifyMsg;

typedef struct {
    uint32_t peer_ip;
    uint32_t peer_asn;
    uint32_t router_id;
    uint16_t config_hold_time;
    uint16_t negotiated_hold_time;
    uint8_t  role;
    uint8_t  is_ebgp;
    uint8_t  is_rr_client;
    uint8_t  use_4byte_as;
    BgpFsmState state;
    uint32_t fsm_transitions;
    uint32_t open_rx;
    uint32_t keepalive_rx;
    uint32_t update_rx;
    uint32_t update_tx;
    uint32_t notify_rx;
    uint32_t notify_tx;
    uint32_t routes_in;
    uint32_t routes_out;
    uint32_t loops_rejected;
    uint32_t policy_rejected;
    uint64_t fsm_trace_hash;
} BgpPeer;

/* Interned Path Attribute Pool entry */
typedef struct {
    uint64_t    hash;
    uint32_t    refcount;
    uint8_t     used;
    BgpPathAttr attr;
} BgpAttrSlot;

typedef struct {
    BgpAttrSlot *slots;
    uint32_t     cap;       /* power of two */
    uint32_t     count;
} BgpAttrPool;

/* Adj-RIB-In entry: one per (prefix, peer_idx) */
typedef struct {
    BgpPrefix prefix;
    uint32_t  attr_id;
    uint32_t  igp_metric;
    uint32_t  seq_num;
    uint8_t   peer_idx;
    uint8_t   active;
    uint8_t   origin_local;
    uint8_t   _pad;
} BgpAdjInEntry;

/* Loc-RIB entry: one per distinct prefix */
#define BGP_MAX_ECMP 4u

typedef struct {
    BgpPrefix prefix;
    uint8_t   active;
    uint8_t   best_peer;
    uint8_t   ecmp_count;
    uint8_t   ecmp_peers[BGP_MAX_ECMP];
    uint32_t  best_attr_id;
    uint32_t  best_igp_metric;
    uint32_t  candidates_eval;
} BgpLocRibEntry;

/* Adj-RIB-Out entry: one per (peer_idx, prefix) */
typedef struct {
    BgpPrefix prefix;
    uint32_t  attr_id;
    uint8_t   peer_idx;
    uint8_t   active;
    uint8_t   dirty;    /* needs UPDATE wire emission */
    uint8_t   withdrawn;/* pending withdrawal emission */
} BgpAdjOutEntry;

/* IGP Next-Hop Reachability Table */
typedef struct {
    uint32_t next_hop;
    uint32_t metric;
    uint8_t  reachable;
} BgpIgpEntry;

/* 32-bit Binary Radix Trie node for Loc-RIB LPM lookups */
typedef struct {
    int32_t  child[2];
    int32_t  loc_rib_idx; /* -1 if no route at this node */
} BgpTrieNode;

typedef struct {
    uint32_t local_asn;
    uint32_t router_id;
    uint32_t cluster_id;
    uint32_t peer_count;
    uint32_t next_seq;
    uint32_t total_notify_errors;
    uint32_t total_wire_bytes_rx;
    uint32_t total_wire_bytes_tx;
    uint32_t total_loopback_ok;
    uint32_t total_loopback_fail;

    BgpPeer     peers[BGP_MAX_PEERS];
    BgpIgpEntry igp[BGP_MAX_IGP_NEXTHOPS];
    uint32_t    igp_count;

    BgpAttrPool    attr_pool;

    BgpAdjInEntry *adj_in;
    uint32_t       adj_in_cap;
    uint32_t       adj_in_count;

    BgpLocRibEntry *loc_rib;
    uint32_t        loc_rib_cap;
    uint32_t        loc_rib_count;

    BgpAdjOutEntry *adj_out;
    uint32_t        adj_out_cap;
    uint32_t        adj_out_count;

    BgpTrieNode    *trie;
    uint32_t        trie_cap;
    uint32_t        trie_count;
} BgpSpeaker;

/* Helper: mask IPv4 address to prefix_len */
static inline uint32_t bgp_mask_ipv4(uint32_t addr, uint8_t len) {
    if (len == 0u) return 0u;
    if (len >= 32u) return addr;
    return addr & (~0u << (32u - len));
}

/* wire_codec.c */
uint16_t bgp_encode_open(uint8_t *buf, uint16_t cap, const BgpOpenMsg *msg);
uint16_t bgp_encode_keepalive(uint8_t *buf, uint16_t cap);
uint16_t bgp_encode_notification(uint8_t *buf, uint16_t cap, const BgpNotifyMsg *msg);
uint16_t bgp_encode_update(uint8_t *buf, uint16_t cap, const BgpUpdateMsg *msg, bool use_4byte_as);

bool bgp_decode_header(const uint8_t *buf, uint16_t len, uint8_t *out_type, uint16_t *out_msg_len, BgpNotifyMsg *err);
bool bgp_decode_open(const uint8_t *buf, uint16_t msg_len, BgpOpenMsg *out, BgpNotifyMsg *err);
bool bgp_decode_update(const uint8_t *buf, uint16_t msg_len, bool use_4byte_as, BgpUpdateMsg *out, BgpNotifyMsg *err);

/* fsm.c */
void bgp_fsm_init_peer(BgpSpeaker *sp, uint32_t peer_idx, uint32_t ip, uint32_t asn,
                       uint32_t router_id, uint8_t role, uint16_t hold_time);
bool bgp_fsm_event(BgpSpeaker *sp, uint32_t peer_idx, BgpFsmEvent evt,
                   const uint8_t *wire_buf, uint16_t wire_len, BgpNotifyMsg *out_notify);

/* policy.c */
bool bgp_as_path_has_loop(const BgpAsPath *p, uint32_t local_asn);
uint32_t bgp_as_path_length(const BgpAsPath *p);
uint32_t bgp_as_path_first_asn(const BgpAsPath *p);
void bgp_as_path_prepend(BgpAsPath *p, uint32_t asn, uint8_t times);
bool bgp_has_community(const BgpPathAttr *a, uint32_t comm);
void bgp_add_community(BgpPathAttr *a, uint32_t comm);
bool bgp_cluster_list_has_loop(const BgpPathAttr *a, uint32_t cluster_id);
bool bgp_policy_import(const BgpSpeaker *sp, const BgpPeer *peer, BgpPrefix pfx, BgpPathAttr *attr);
bool bgp_policy_export(const BgpSpeaker *sp, const BgpPeer *src_peer, const BgpPeer *dst_peer,
                       BgpPrefix pfx, BgpPathAttr *attr);

/* rib.c */
void bgp_speaker_init(BgpSpeaker *sp, uint32_t local_asn, uint32_t router_id, uint32_t cluster_id);
void bgp_igp_set(BgpSpeaker *sp, uint32_t next_hop, uint32_t metric, bool reachable);
bool bgp_igp_lookup(const BgpSpeaker *sp, uint32_t next_hop, uint32_t *out_metric);
uint32_t bgp_attr_intern(BgpAttrPool *pool, const BgpPathAttr *attr);
void bgp_adj_in_process_update(BgpSpeaker *sp, uint32_t peer_idx, const BgpUpdateMsg *upd);
void bgp_adj_in_purge_peer(BgpSpeaker *sp, uint32_t peer_idx);
void bgp_recompute_loc_rib(BgpSpeaker *sp);
void bgp_recompute_adj_out(BgpSpeaker *sp);
uint32_t bgp_emit_and_verify_adj_out(BgpSpeaker *sp, uint64_t *wire_hash_acc);
void bgp_build_lpm_trie(BgpSpeaker *sp);
int32_t bgp_lpm_lookup(const BgpSpeaker *sp, uint32_t ip);

/* scenario.c */
uint64_t bgp_run_full_scenario(void);

#endif /* BGP_TYPES_H */
