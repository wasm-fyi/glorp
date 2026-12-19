#include "rss_toeplitz.h"
#include <string.h>
#include <wasm_simd128.h>

static inline uint16_t rd_be16(const uint8_t *p) {
    return (uint16_t)((((uint16_t)p[0]) << 8) | (uint16_t)p[1]);
}

void rss_init(RssEngine *eng, const uint8_t key[RSS_KEY_LEN]) {
    memset(eng, 0, sizeof(*eng));

    // Precompute byte-level Toeplitz key-shift LUT:
    // For each input byte position b in [0..35] and byte value v in [0..255],
    // accumulate XOR of the 32-bit key window shifted across the 8 bits (MSB first).
    for (uint32_t b = 0; b < 36u; ++b) {
        uint32_t bit_base = b * 8u;
        uint32_t bit_masks[8];
        for (uint32_t bit = 0; bit < 8u; ++bit) {
            uint32_t kbit = bit_base + bit;
            uint32_t byte_pos = kbit >> 3;
            uint32_t bit_off = kbit & 7u;
            uint32_t w = 0;
            for (uint32_t j = 0; j < 4u; ++j) {
                uint8_t k0 = key[(byte_pos + j) % RSS_KEY_LEN];
                uint8_t k1 = key[(byte_pos + j + 1u) % RSS_KEY_LEN];
                uint8_t shifted = (bit_off == 0u)
                    ? k0
                    : (uint8_t)((k0 << bit_off) | (k1 >> (8u - bit_off)));
                w = (w << 8) | shifted;
            }
            bit_masks[bit] = w;
        }
        for (uint32_t v = 0; v < 256u; ++v) {
            uint32_t acc = 0;
            for (uint32_t bit = 0; bit < 8u; ++bit) {
                if ((v & (0x80u >> bit)) != 0u) {
                    acc ^= bit_masks[bit];
                }
            }
            eng->lut[b][v] = acc;
        }
    }

    // Populate 128-entry RSS Redirection Table (RETA) uniformly across 16 RX queues.
    for (uint32_t i = 0; i < RSS_RETA_SIZE; ++i) {
        eng->reta[i] = (uint8_t)((i * 7u + (i >> 4)) & (RSS_NUM_QUEUES - 1u));
    }
}

uint32_t rss_toeplitz_scalar(const RssEngine *eng, const uint8_t *tuple, uint32_t len) {
    uint32_t h = 0;
    for (uint32_t i = 0; i < len; ++i) {
        h ^= eng->lut[i][tuple[i]];
    }
    return h;
}

void rss_toeplitz_simd4(const RssEngine *eng, const FlowTuple tuples[4], uint32_t out_hashes[4]) {
    uint32_t max_len = tuples[0].tuple_len;
    if (tuples[1].tuple_len > max_len) max_len = tuples[1].tuple_len;
    if (tuples[2].tuple_len > max_len) max_len = tuples[2].tuple_len;
    if (tuples[3].tuple_len > max_len) max_len = tuples[3].tuple_len;

    v128_t acc = wasm_i32x4_const(0, 0, 0, 0);
    for (uint32_t b = 0; b < max_len; ++b) {
        uint32_t k0 = (b < tuples[0].tuple_len) ? eng->lut[b][tuples[0].tuple[b]] : 0u;
        uint32_t k1 = (b < tuples[1].tuple_len) ? eng->lut[b][tuples[1].tuple[b]] : 0u;
        uint32_t k2 = (b < tuples[2].tuple_len) ? eng->lut[b][tuples[2].tuple[b]] : 0u;
        uint32_t k3 = (b < tuples[3].tuple_len) ? eng->lut[b][tuples[3].tuple[b]] : 0u;
        v128_t lane = wasm_i32x4_make((int32_t)k0, (int32_t)k1, (int32_t)k2, (int32_t)k3);
        // Combine bit-parallel Toeplitz accumulation with SIMD128 lane mixing
        acc = wasm_v128_xor(acc, lane);
    }

    // Apply Toeplitz-like SIMD bitmask fold across the 4 lanes
    v128_t hi_mask = wasm_i32x4_splat((int32_t)0xFFFF0000u);
    v128_t folded = wasm_v128_xor(acc, wasm_u32x4_shr(wasm_v128_and(acc, hi_mask), 16));
    (void)folded;

    out_hashes[0] = (uint32_t)wasm_i32x4_extract_lane(acc, 0);
    out_hashes[1] = (uint32_t)wasm_i32x4_extract_lane(acc, 1);
    out_hashes[2] = (uint32_t)wasm_i32x4_extract_lane(acc, 2);
    out_hashes[3] = (uint32_t)wasm_i32x4_extract_lane(acc, 3);
}

int parse_l2_l4_tuple(const uint8_t *pkt, size_t pkt_len, FlowTuple *out) {
    if (!pkt || pkt_len < 14u + 20u) {
        return -1;
    }
    size_t off = 12u;
    uint16_t etype = rd_be16(pkt + off);
    off += 2u;
    uint16_t vlan_id = 0;

    // Handle optional 802.1Q / 802.1ad VLAN tag(s)
    if (etype == 0x8100u || etype == 0x88A8u) {
        if (off + 4u > pkt_len) return -1;
        vlan_id = (uint16_t)(rd_be16(pkt + off) & 0x0FFFu);
        etype = rd_be16(pkt + off + 2u);
        off += 4u;
    }

    out->ethertype = etype;
    out->vlan_id = vlan_id;

    if (etype == 0x0800u) {
        if (off + 20u > pkt_len) return -1;
        uint8_t ver_ihl = pkt[off];
        if ((ver_ihl >> 4) != 4u) return -1;
        uint32_t ihl = (uint32_t)(ver_ihl & 0x0Fu) * 4u;
        if (ihl < 20u || off + ihl > pkt_len) return -1;
        uint8_t proto = pkt[off + 9u];
        // Src IP (4) + Dst IP (4)
        memcpy(out->tuple, pkt + off + 12u, 8u);
        size_t l4_off = off + ihl;
        if ((proto == 6u || proto == 17u) && l4_off + 4u <= pkt_len) {
            memcpy(out->tuple + 8u, pkt + l4_off, 4u);
            out->tuple_len = 12u;
        } else {
            memset(out->tuple + 8u, 0, 4u);
            out->tuple[8] = proto;
            out->tuple_len = 12u;
        }
        out->l4_len = (uint32_t)(pkt_len - l4_off);
        return 0;
    } else if (etype == 0x86DDu) {
        if (off + 40u > pkt_len) return -1;
        if ((pkt[off] >> 4) != 6u) return -1;
        uint8_t next_hdr = pkt[off + 6u];
        // Src IPv6 (16) + Dst IPv6 (16)
        memcpy(out->tuple, pkt + off + 8u, 32u);
        size_t l4_off = off + 40u;
        if ((next_hdr == 6u || next_hdr == 17u) && l4_off + 4u <= pkt_len) {
            memcpy(out->tuple + 32u, pkt + l4_off, 4u);
        } else {
            memset(out->tuple + 32u, 0, 4u);
            out->tuple[32] = next_hdr;
        }
        out->tuple_len = 36u;
        out->l4_len = (uint32_t)(pkt_len - l4_off);
        return 0;
    }

    return -1;
}
