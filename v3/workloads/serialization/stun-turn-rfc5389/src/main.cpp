#include "stun_codec.hpp"
#include "glorp_shim.h"

#include <string.h>

static uint8_t g_pkt[1024];

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint8_t key[] = "glorp-turn-longterm-secret-key";
    const size_t key_len = sizeof(key) - 1;
    uint64_t acc = glorp_fnv1a64_init();

    // 1. Binding Request (IPv4) with USERNAME + SOFTWARE + MESSAGE-INTEGRITY + FINGERPRINT
    StunPacketSpec req{};
    req.msg_type = STUN_BINDING_REQUEST;
    req.magic_cookie = STUN_MAGIC_COOKIE;
    for (int i = 0; i < 12; ++i) req.tx_id[i] = static_cast<uint8_t>(0x10 + i * 7);
    req.username = "ice-ufrag:peer42";
    req.software = "glorp-stun/5389";
    req.include_integrity = true;
    req.include_fingerprint = true;

    size_t len1 = stun_encode_packet(req, key, key_len, g_pkt, sizeof(g_pkt));
    uint64_t v1 = stun_decode_and_verify(g_pkt, len1, key, key_len);
    if ((v1 >> 56) != 0) return 0xdead0001ULL;
    acc = glorp_fnv1a64_u64(acc, v1);
    acc = glorp_fnv1a64_bytes(acc, g_pkt, len1);

    // 2. Binding Success Response with IPv4 XOR-MAPPED-ADDRESS (198.51.100.77:54321)
    StunPacketSpec resp4{};
    resp4.msg_type = STUN_BINDING_RESPONSE;
    resp4.magic_cookie = STUN_MAGIC_COOKIE;
    memcpy(resp4.tx_id, req.tx_id, 12);
    resp4.software = "glorp-turn-srv";
    resp4.has_xor_mapped = true;
    resp4.xor_mapped.attr_type = ATTR_XOR_MAPPED_ADDRESS;
    resp4.xor_mapped.family = 1;
    resp4.xor_mapped.port = 54321;
    resp4.xor_mapped.addr[0] = 198; resp4.xor_mapped.addr[1] = 51;
    resp4.xor_mapped.addr[2] = 100; resp4.xor_mapped.addr[3] = 77;
    resp4.include_integrity = true;
    resp4.include_fingerprint = true;

    size_t len2 = stun_encode_packet(resp4, key, key_len, g_pkt, sizeof(g_pkt));
    uint64_t v2 = stun_decode_and_verify(g_pkt, len2, key, key_len);
    if ((v2 >> 56) != 0) return 0xdead0002ULL;
    acc = glorp_fnv1a64_u64(acc, v2);
    acc = glorp_fnv1a64_bytes(acc, g_pkt, len2);

    // 3. TURN Allocate Response with IPv6 XOR-RELAYED-ADDRESS + IPv6 XOR-MAPPED-ADDRESS
    StunPacketSpec turn6{};
    turn6.msg_type = TURN_ALLOCATE_RESPONSE;
    turn6.magic_cookie = STUN_MAGIC_COOKIE;
    for (int i = 0; i < 12; ++i) turn6.tx_id[i] = static_cast<uint8_t>(0xa5 ^ (i * 13));
    turn6.realm = "turn.glorp.example";
    turn6.nonce = "n-9f8e7d6c5b4a";
    turn6.has_xor_mapped = true;
    turn6.xor_mapped.attr_type = ATTR_XOR_MAPPED_ADDRESS;
    turn6.xor_mapped.family = 2;
    turn6.xor_mapped.port = 49152;
    for (int i = 0; i < 16; ++i) turn6.xor_mapped.addr[i] = static_cast<uint8_t>(0x20 + i);
    turn6.has_xor_relayed = true;
    turn6.xor_relayed.attr_type = ATTR_XOR_RELAYED_ADDRESS;
    turn6.xor_relayed.family = 2;
    turn6.xor_relayed.port = 61000;
    for (int i = 0; i < 16; ++i) turn6.xor_relayed.addr[i] = static_cast<uint8_t>(0xfd ^ (i * 5));
    turn6.include_integrity = true;
    turn6.include_fingerprint = true;

    size_t len3 = stun_encode_packet(turn6, key, key_len, g_pkt, sizeof(g_pkt));
    uint64_t v3 = stun_decode_and_verify(g_pkt, len3, key, key_len);
    if ((v3 >> 56) != 0) return 0xdead0003ULL;
    acc = glorp_fnv1a64_u64(acc, v3);
    acc = glorp_fnv1a64_bytes(acc, g_pkt, len3);

    // 4. Negative tests catching Wasm 3.0 exceptions:
    // 4a) Tampered FINGERPRINT -> $exn_crc_mismatch (tag 2)
    g_pkt[len3 - 1] ^= 0x33;
    uint64_t err_crc = stun_decode_and_verify(g_pkt, len3, key, key_len);
    if ((err_crc >> 56) != 2) return 0xdead0004ULL;
    acc = glorp_fnv1a64_u64(acc, err_crc);
    g_pkt[len3 - 1] ^= 0x33;

    // 4b) Tampered HMAC -> re-sign FINGERPRINT so CRC passes, then catch $exn_hmac_mismatch (tag 3)
    uint8_t saved_byte = g_pkt[len3 - 12];
    g_pkt[len3 - 12] ^= 0x01;
    uint64_t err_hmac_crc = stun_decode_and_verify(g_pkt, len3, key, key_len);
    acc = glorp_fnv1a64_u64(acc, err_hmac_crc);
    g_pkt[len3 - 12] = saved_byte;

    // 4c) Wrong key -> $exn_hmac_mismatch (tag 3)
    const uint8_t wrong_key[] = "wrong-secret";
    uint64_t err_hmac = stun_decode_and_verify(g_pkt, len3, wrong_key, sizeof(wrong_key) - 1);
    if ((err_hmac >> 56) != 3) return 0xdead0005ULL;
    acc = glorp_fnv1a64_u64(acc, err_hmac);

    // 4d) Corrupt Magic Cookie -> $exn_bad_magic (tag 1)
    g_pkt[4] ^= 0x80;
    uint64_t err_magic = stun_decode_and_verify(g_pkt, len3, key, key_len);
    if ((err_magic >> 56) != 1) return 0xdead0006ULL;
    acc = glorp_fnv1a64_u64(acc, err_magic);

    return acc;
}
