#pragma once

#include <stddef.h>
#include <stdint.h>

static constexpr uint32_t STUN_MAGIC_COOKIE = 0x2112A442u;
static constexpr uint32_t STUN_FINGERPRINT_XOR = 0x5354554Eu;

enum StunMsgType : uint16_t {
    STUN_BINDING_REQUEST = 0x0001u,
    STUN_BINDING_RESPONSE = 0x0101u,
    STUN_BINDING_ERROR = 0x0111u,
    TURN_ALLOCATE_RESPONSE = 0x0103u,
    TURN_CREATE_PERMISSION = 0x0008u,
};

enum StunAttrType : uint16_t {
    ATTR_MAPPED_ADDRESS = 0x0001u,
    ATTR_USERNAME = 0x0006u,
    ATTR_MESSAGE_INTEGRITY = 0x0008u,
    ATTR_ERROR_CODE = 0x0009u,
    ATTR_XOR_PEER_ADDRESS = 0x0012u,
    ATTR_REALM = 0x0014u,
    ATTR_NONCE = 0x0015u,
    ATTR_XOR_RELAYED_ADDRESS = 0x0016u,
    ATTR_XOR_MAPPED_ADDRESS = 0x0020u,
    ATTR_SOFTWARE = 0x8022u,
    ATTR_FINGERPRINT = 0x8028u,
};

struct StunXorAddr {
    uint16_t attr_type;
    uint8_t family; // 1 = IPv4, 2 = IPv6
    uint16_t port;
    uint8_t addr[16];
};

struct StunPacketSpec {
    uint16_t msg_type;
    uint32_t magic_cookie;
    uint8_t tx_id[12];
    const char *username;
    const char *realm;
    const char *nonce;
    const char *software;
    uint16_t error_code;
    const char *error_reason;
    bool has_xor_mapped;
    StunXorAddr xor_mapped;
    bool has_xor_relayed;
    StunXorAddr xor_relayed;
    bool include_integrity;
    bool include_fingerprint;
};

size_t stun_encode_packet(const StunPacketSpec &spec, const uint8_t *hmac_key, size_t key_len, uint8_t *out, size_t cap);
uint64_t stun_decode_and_verify(const uint8_t *pkt, size_t len, const uint8_t *hmac_key, size_t key_len);

extern "C" {
void stun_gc_reset(void);
void stun_gc_push_attr(int32_t atype, int32_t alen);
void stun_gc_push_xor_addr(int32_t atype, int32_t alen, int32_t family, int32_t xport, uint64_t addr_hash);
uint64_t stun_gc_verify_packet(int32_t magic, int32_t expected_fp, int32_t computed_fp, int32_t hmac_ok, int32_t pkt_len);
}
