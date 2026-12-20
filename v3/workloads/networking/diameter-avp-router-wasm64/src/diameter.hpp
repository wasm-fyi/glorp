#ifndef DIAMETER_AVP_ROUTER_HPP
#define DIAMETER_AVP_ROUTER_HPP

#include <stddef.h>
#include <stdint.h>

namespace diameter {

// Diameter Command Codes (RFC 6733 / RFC 8506 / 3GPP TS 29.272)
constexpr uint32_t CMD_CER_CEA = 257;
constexpr uint32_t CMD_AAR_AAA = 265;
constexpr uint32_t CMD_CCR_CCA = 272;
constexpr uint32_t CMD_DWR_DWA = 280;
constexpr uint32_t CMD_UDR_UDA = 306;
constexpr uint32_t CMD_ULR_ULA = 316;

// Application IDs
constexpr uint32_t APP_BASE           = 0;
constexpr uint32_t APP_CREDIT_CONTROL = 4;
constexpr uint32_t APP_3GPP_RX        = 16777236;
constexpr uint32_t APP_3GPP_S6A       = 16777251;

// Vendor IDs
constexpr uint32_t VENDOR_3GPP = 10415;

// AVP Codes
constexpr uint32_t AVP_SESSION_ID             = 263;
constexpr uint32_t AVP_ORIGIN_HOST            = 264;
constexpr uint32_t AVP_ORIGIN_REALM           = 296;
constexpr uint32_t AVP_DESTINATION_REALM      = 283;
constexpr uint32_t AVP_DESTINATION_HOST       = 293;
constexpr uint32_t AVP_RESULT_CODE            = 268;
constexpr uint32_t AVP_AUTH_APP_ID            = 258;
constexpr uint32_t AVP_VENDOR_ID              = 266;
constexpr uint32_t AVP_VENDOR_SPEC_APP_ID     = 260; // Grouped
constexpr uint32_t AVP_ROUTE_RECORD           = 282;
constexpr uint32_t AVP_PROXY_INFO             = 284; // Grouped
constexpr uint32_t AVP_PROXY_HOST             = 280;
constexpr uint32_t AVP_PROXY_STATE            = 33;
constexpr uint32_t AVP_CC_REQUEST_TYPE        = 416;
constexpr uint32_t AVP_CC_REQUEST_NUMBER      = 415;
constexpr uint32_t AVP_SUBSCRIPTION_ID        = 443; // Grouped
constexpr uint32_t AVP_SUBSCRIPTION_ID_TYPE   = 450;
constexpr uint32_t AVP_SUBSCRIPTION_ID_DATA   = 444;
constexpr uint32_t AVP_MULTI_SERVICES_CC      = 456; // Grouped
constexpr uint32_t AVP_REQ_SERVICE_UNIT       = 437; // Grouped
constexpr uint32_t AVP_GRANTED_SERVICE_UNIT   = 431; // Grouped
constexpr uint32_t AVP_CC_TOTAL_OCTETS        = 421;
constexpr uint32_t AVP_CC_TIME                = 420;
constexpr uint32_t AVP_RATING_GROUP           = 432;
constexpr uint32_t AVP_SIGNED_QUOTA_DELTA     = 1401; // 3GPP vendor-specific signed int32/int64 test

// Header Flags
constexpr uint8_t FLAG_REQUEST     = 0x80;
constexpr uint8_t FLAG_PROXIABLE   = 0x40;
constexpr uint8_t FLAG_ERROR       = 0x20;
constexpr uint8_t FLAG_RETRANSMIT  = 0x10;

// AVP Flags
constexpr uint8_t AVP_FLAG_VENDOR    = 0x80;
constexpr uint8_t AVP_FLAG_MANDATORY = 0x40;
constexpr uint8_t AVP_FLAG_PROTECTED = 0x20;

// Result Codes (RFC 6733)
constexpr uint32_t DIAMETER_SUCCESS             = 2001;
constexpr uint32_t DIAMETER_AVP_UNSUPPORTED     = 5001;
constexpr uint32_t DIAMETER_UNABLE_TO_DELIVER   = 3002;
constexpr uint32_t DIAMETER_REALM_NOT_SERVED    = 3003;
constexpr uint32_t DIAMETER_LOOP_DETECTED       = 3005;
constexpr uint32_t DIAMETER_INVALID_AVP_LENGTH  = 5014;

struct DiameterHeader {
    uint8_t  version;
    uint32_t length;
    uint8_t  flags;
    uint32_t cmd_code;
    uint32_t app_id;
    uint32_t hbh_id;
    uint32_t e2e_id;
};

struct AvpCursorFrame {
    size_t offset;
    size_t end;
    uint32_t parent_code;
};

struct ParsedSummary {
    DiameterHeader hdr;
    uint32_t result_code;
    uint32_t avp_count;
    uint32_t grouped_count;
    uint32_t max_depth;
    uint32_t vendor_avps;
    uint32_t mandatory_avps;
    uint32_t route_record_count;
    int64_t  signed_quota_sum;
    uint64_t octets_sum;
    char     origin_host[48];
    uint8_t  origin_host_len;
    char     dest_realm[48];
    uint8_t  dest_realm_len;
    uint32_t route_hash_fold;
    bool     has_loop;
};

struct RouteEntry {
    uint64_t key_hash;
    uint32_t app_id;
    uint16_t peer_id;
    uint16_t metric;
    char     realm[48];
    uint8_t  realm_len;
    char     next_hop[48];
    uint8_t  next_hop_len;
    bool     occupied;
};

struct PendingTx {
    uint32_t out_hbh_id;
    uint32_t in_hbh_id;
    uint32_t e2e_id;
    uint16_t src_peer;
    bool     active;
};

class AvpWriter {
public:
    AvpWriter(uint8_t *buf, size_t cap);

    void begin_message(uint8_t flags, uint32_t cmd_code, uint32_t app_id,
                       uint32_t hbh_id, uint32_t e2e_id);
    size_t finish_message();

    void write_avp_bytes(uint32_t code, uint8_t flags, uint32_t vendor_id,
                         const uint8_t *payload, size_t len);
    void write_avp_str(uint32_t code, uint8_t flags, uint32_t vendor_id,
                       const char *str, size_t len);
    void write_avp_u32(uint32_t code, uint8_t flags, uint32_t vendor_id, uint32_t v);
    void write_avp_i32(uint32_t code, uint8_t flags, uint32_t vendor_id, int32_t v);
    void write_avp_u64(uint32_t code, uint8_t flags, uint32_t vendor_id, uint64_t v);

    size_t begin_grouped(uint32_t code, uint8_t flags, uint32_t vendor_id);
    void   end_grouped(size_t start_offset);

private:
    uint8_t *buf_;
    size_t cap_;
    size_t pos_;
};

class DiameterRouter {
public:
    void init(const char *local_host, size_t local_host_len);
    bool add_route(uint32_t app_id, const char *realm, size_t realm_len,
                   const char *next_hop, size_t next_hop_len,
                   uint16_t peer_id, uint16_t metric);

    // Parse message iteratively with explicit grouped-AVP stack, validate flags/padding,
    // and route request/answer while rewriting Hop-by-Hop ID and appending Route-Record.
    uint32_t process_and_route(const uint8_t *in_msg, size_t in_len,
                               uint8_t *out_msg, size_t out_cap,
                               size_t *out_len, ParsedSummary *summary);

private:
    static constexpr size_t ROUTE_SLOTS = 64;
    static constexpr size_t TX_SLOTS = 128;

    RouteEntry routes_[ROUTE_SLOTS];
    PendingTx  tx_table_[TX_SLOTS];
    char       local_host_[48];
    uint8_t    local_host_len_;
    uint32_t   next_hbh_;

    static uint64_t hash_route(uint32_t app_id, const char *realm, size_t len);
    const RouteEntry *lookup_route(uint32_t app_id, const char *realm, size_t len) const;
    bool parse_avps(const uint8_t *buf, size_t len, ParsedSummary *out) const;
    static bool is_grouped_avp(uint32_t code, uint32_t vendor_id);
    static bool is_known_mandatory_avp(uint32_t code, uint32_t vendor_id);
};

} // namespace diameter

#endif // DIAMETER_AVP_ROUTER_HPP
