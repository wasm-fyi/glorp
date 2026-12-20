module of13_types;

extern (C) @nogc nothrow:

// OpenFlow 1.3 constants
enum ubyte OFP_VERSION = 4;
enum ubyte OFPT_FLOW_MOD = 14;

enum ubyte OFPFC_ADD = 0;
enum ubyte OFPFC_MODIFY = 1;
enum ubyte OFPFC_DELETE = 3;

enum ushort OFPMT_OXM = 1;
enum ushort OFPXMC_OPENFLOW_BASIC = 0x8000;

// OXM Basic Match Fields
enum ubyte OFPXMT_OFB_IN_PORT    = 0;
enum ubyte OFPXMT_OFB_METADATA   = 2;
enum ubyte OFPXMT_OFB_ETH_DST    = 3;
enum ubyte OFPXMT_OFB_ETH_SRC    = 4;
enum ubyte OFPXMT_OFB_ETH_TYPE   = 5;
enum ubyte OFPXMT_OFB_VLAN_VID   = 6;
enum ubyte OFPXMT_OFB_VLAN_PCP   = 7;
enum ubyte OFPXMT_OFB_IP_DSCP    = 8;
enum ubyte OFPXMT_OFB_IP_PROTO   = 10;
enum ubyte OFPXMT_OFB_IPV4_SRC   = 11;
enum ubyte OFPXMT_OFB_IPV4_DST   = 12;
enum ubyte OFPXMT_OFB_TCP_SRC    = 13;
enum ubyte OFPXMT_OFB_TCP_DST    = 14;
enum ubyte OFPXMT_OFB_UDP_SRC    = 15;
enum ubyte OFPXMT_OFB_UDP_DST    = 16;
enum ubyte OFPXMT_OFB_MPLS_LABEL = 34;
enum ubyte OFPXMT_OFB_TUNNEL_ID  = 38;

enum ushort OFPVID_PRESENT = 0x1000;
enum uint OFPP_CONTROLLER = 0xFFFFFFFDu;
enum uint OFPP_FLOOD      = 0xFFFFFFFBu;
enum uint OFPP_ANY        = 0xFFFFFFFFu;

// Instruction Types
enum ushort OFPIT_GOTO_TABLE     = 1;
enum ushort OFPIT_WRITE_METADATA = 2;
enum ushort OFPIT_WRITE_ACTIONS  = 3;
enum ushort OFPIT_APPLY_ACTIONS  = 4;
enum ushort OFPIT_CLEAR_ACTIONS  = 5;
enum ushort OFPIT_METER          = 6;

// Action Types
enum ushort OFPAT_OUTPUT     = 0;
enum ushort OFPAT_PUSH_VLAN  = 17;
enum ushort OFPAT_POP_VLAN   = 18;
enum ushort OFPAT_PUSH_MPLS  = 19;
enum ushort OFPAT_POP_MPLS   = 20;
enum ushort OFPAT_SET_QUEUE  = 21;
enum ushort OFPAT_GROUP      = 22;
enum ushort OFPAT_SET_NW_TTL = 23;
enum ushort OFPAT_DEC_NW_TTL = 24;
enum ushort OFPAT_SET_FIELD  = 25;

enum ubyte OFPGT_ALL      = 0;
enum ubyte OFPGT_SELECT   = 1;
enum ubyte OFPGT_FF       = 3;

enum size_t NUM_TABLES        = 8;
enum size_t MAX_FLOWS_PER_TBL = 64;
enum size_t MAX_ACTIONS_LIST  = 8;
enum size_t MAX_GROUPS        = 16;
enum size_t MAX_BUCKETS       = 4;
enum size_t MAX_METERS        = 16;

// Match presence bitmask
enum uint MATCH_IN_PORT    = 1u << 0;
enum uint MATCH_METADATA   = 1u << 1;
enum uint MATCH_ETH_DST    = 1u << 2;
enum uint MATCH_ETH_SRC    = 1u << 3;
enum uint MATCH_ETH_TYPE   = 1u << 4;
enum uint MATCH_VLAN_VID   = 1u << 5;
enum uint MATCH_VLAN_PCP   = 1u << 6;
enum uint MATCH_IP_DSCP    = 1u << 7;
enum uint MATCH_IP_PROTO   = 1u << 8;
enum uint MATCH_IPV4_SRC   = 1u << 9;
enum uint MATCH_IPV4_DST   = 1u << 10;
enum uint MATCH_TCP_SRC    = 1u << 11;
enum uint MATCH_TCP_DST    = 1u << 12;
enum uint MATCH_UDP_SRC    = 1u << 13;
enum uint MATCH_UDP_DST    = 1u << 14;
enum uint MATCH_MPLS_LABEL = 1u << 15;
enum uint MATCH_TUNNEL_ID  = 1u << 16;

struct MatchSpec {
    uint   mask_bits;
    uint   in_port;
    ulong  metadata;
    ulong  metadata_mask;
    ulong  tunnel_id;
    ulong  tunnel_id_mask;
    ulong  eth_dst;       // lower 48 bits
    ulong  eth_dst_mask;
    ulong  eth_src;
    ulong  eth_src_mask;
    uint   ipv4_src;
    uint   ipv4_src_mask;
    uint   ipv4_dst;
    uint   ipv4_dst_mask;
    uint   mpls_label;
    ushort eth_type;
    ushort vlan_vid;
    ushort vlan_vid_mask;
    ushort tcp_src;
    ushort tcp_dst;
    ushort udp_src;
    ushort udp_dst;
    ubyte  vlan_pcp;
    ubyte  ip_dscp;
    ubyte  ip_proto;
}

struct OfAction {
    ushort type;
    ubyte  oxm_field;
    ubyte  pad;
    uint   arg;       // port, queue, group_id, ethertype, or 32-bit field val
    ulong  arg64;     // 48-bit MAC or 64-bit metadata/tunnel
}

struct ActionList {
    ubyte    count;
    OfAction[MAX_ACTIONS_LIST] items;
}

struct FlowEntry {
    bool       active;
    ubyte      table_id;
    ushort     priority;
    ulong      cookie;
    MatchSpec  match;
    bool       has_write_meta;
    ulong      write_meta_val;
    ulong      write_meta_mask;
    bool       clear_actions;
    uint       meter_id;        // 0 = none
    ubyte      goto_table;      // 0xff = none
    ActionList apply_actions;
    ActionList write_actions;
    ulong      packet_count;
    ulong      byte_count;
}

struct FlowTable {
    uint      count;
    uint      lookup_hits;
    uint      table_misses;
    FlowEntry[MAX_FLOWS_PER_TBL] entries;
}

struct ActionSet {
    bool   has_pop_vlan;
    bool   has_push_vlan;
    ushort push_vlan_etype;
    bool   has_pop_mpls;
    ushort pop_mpls_etype;
    bool   has_push_mpls;
    ushort push_mpls_etype;
    bool   has_dec_ttl;
    bool   has_set_ttl;
    ubyte  set_ttl_val;
    bool   has_set_dscp;
    ubyte  set_dscp_val;
    bool   has_set_vlan;
    ushort set_vlan_vid;
    bool   has_set_eth_dst;
    ulong  set_eth_dst;
    bool   has_set_ipv4_src;
    uint   set_ipv4_src;
    bool   has_queue;
    uint   queue_id;
    bool   has_group;
    uint   group_id;
    bool   has_output;
    uint   output_port;
}

struct GroupBucket {
    ushort     weight;
    uint       watch_port;
    bool       port_up;
    ActionList actions;
}

struct GroupEntry {
    bool   active;
    uint   group_id;
    ubyte  type;
    uint   bucket_count;
    ulong  pkt_count;
    GroupBucket[MAX_BUCKETS] buckets;
}

struct MeterEntry {
    bool  active;
    uint  meter_id;
    uint  rate_kbps;
    uint  burst_bytes;
    int   tokens;
    ulong dropped_pkts;
    ulong remarked_pkts;
}

struct PacketCtx {
    uint   in_port;
    ulong  metadata;
    ulong  tunnel_id;
    ulong  eth_dst;
    ulong  eth_src;
    ushort eth_type;
    ushort vlan_vid;    // bit 12 = OFPVID_PRESENT
    ubyte  vlan_pcp;
    bool   has_mpls;
    uint   mpls_label;
    ubyte  ip_dscp;
    ubyte  ip_proto;
    byte   nw_ttl;      // signed for sign-ext TTL checks
    uint   ipv4_src;
    uint   ipv4_dst;
    ushort tcp_src;
    ushort tcp_dst;
    ushort udp_src;
    ushort udp_dst;
    uint   pkt_bytes;
    uint   queue_id;
    uint   egress_port;
    bool   dropped;
}

struct OfSwitch {
    FlowTable[NUM_TABLES] tables;
    GroupEntry[MAX_GROUPS] groups;
    MeterEntry[MAX_METERS] meters;
    ulong total_pkts;
    ulong forwarded_pkts;
    ulong dropped_pkts;
    ulong controller_pkts;
    ulong flow_mods_applied;
    ulong pipeline_digest;
}

// Shim & xxHash externs
void* glorp_malloc(size_t size);
void* glorp_calloc(size_t nmemb, size_t size);
void  glorp_heap_reset();
void* memcpy(void* dst, const(void)* src, size_t n);
void* memmove(void* dst, const(void)* src, size_t n);
void* memset(void* dst, int c, size_t n);
ulong XXH64(const(void)* input, size_t length, ulong seed);
