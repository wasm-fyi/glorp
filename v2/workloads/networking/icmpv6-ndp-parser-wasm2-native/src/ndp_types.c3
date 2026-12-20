module ndp_types;

const char NDP_RS       = 133;
const char NDP_RA       = 134;
const char NDP_NS       = 135;
const char NDP_NA       = 136;
const char NDP_REDIRECT = 137;

const char OPT_SLLA        = 1;
const char OPT_TLLA        = 2;
const char OPT_PREFIX_INFO = 3;
const char OPT_REDIRECT    = 4;
const char OPT_MTU         = 5;
const char OPT_RDNSS       = 25;

const usz MAX_NDP_OPTS  = 12;
const usz MAX_NEIGHBORS = 32;
const usz MAX_PREFIXES  = 8;
const usz MAX_DAD_ADDRS = 8;

enum NdpError : char {
    OK,
    TOO_SHORT,
    BAD_HOP_LIMIT,
    BAD_CHECKSUM,
    BAD_CODE,
    BAD_OPTION_LEN,
    INVALID_TARGET,
    UNKNOWN_TYPE,
}

enum NeighborState : char {
    FREE,
    INCOMPLETE,
    REACHABLE,
    STALE,
    DELAY,
    PROBE,
}

enum DadState : char {
    UNUSED,
    TENTATIVE,
    PREFERRED,
    DUPLICATE,
}

struct NdpOptionView {
    char type;
    char len_units; // in 8-octet units
    ushort offset;
    ushort byte_len;
}

struct SlaacPrefix {
    char[16] prefix;
    char prefix_len;
    bool on_link;
    bool autonomous;
    uint valid_lifetime;
    uint preferred_lifetime;
}

struct NdpParsed {
    char icmp_type;
    char icmp_code;
    char ra_cur_hop_limit;
    char ra_flags;
    ushort ra_router_lifetime;
    uint ra_reachable_time;
    uint ra_retrans_timer;
    char na_flags; // R=0x80, S=0x40, O=0x20
    char[16] target_addr;
    bool has_slla;
    bool has_tlla;
    char[6] slla;
    char[6] tlla;
    uint mtu;
    bool has_mtu;
    char[16] rdnss_addr;
    bool has_rdnss;
    ushort opt_count;
    NdpOptionView[MAX_NDP_OPTS] opts;
    ushort prefix_count;
    SlaacPrefix[MAX_PREFIXES] prefixes;
}

struct NeighborEntry {
    NeighborState state;
    char[16] ip;
    char[6] ll_addr;
    bool has_ll;
    bool is_router;
    uint last_tick;
    ushort probes_sent;
}

struct DadEntry {
    DadState state;
    char[16] ip;
    ushort ticks_elapsed;
    ushort conflict_count;
}

struct NdpContext {
    NeighborEntry[MAX_NEIGHBORS] neighbors;
    DadEntry[MAX_DAD_ADDRS] dad_addrs;
    SlaacPrefix[MAX_PREFIXES] slaac_prefixes;
    ushort slaac_count;
    uint link_mtu;
    uint cur_tick;
    uint dad_conflicts;
    uint packets_accepted;
    uint packets_rejected;
}
