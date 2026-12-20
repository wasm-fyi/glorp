#include "glorp_shim.h"
#include "rss_toeplitz.h"
#include "xxhash.h"
#include <stdint.h>
#include <string.h>

// Standard Microsoft RSS default Toeplitz 40-byte key
static const uint8_t kDefaultRssKey[RSS_KEY_LEN] = {
    0x6d, 0x5a, 0x56, 0xda, 0x25, 0x5b, 0x0e, 0xc2,
    0x41, 0x67, 0x25, 0x3d, 0x43, 0xa3, 0x8f, 0xb0,
    0xd0, 0xca, 0x2b, 0xcb, 0xae, 0x7b, 0x30, 0xb4,
    0x77, 0xcb, 0x2d, 0xa3, 0x80, 0x30, 0xf2, 0x0c,
    0x6a, 0x42, 0xb7, 0x3b, 0xbe, 0xac, 0x01, 0xfa
};

static size_t build_synth_packet(uint8_t *buf, uint64_t *rng, uint32_t idx) {
    uint64_t r0 = glorp_splitmix64(rng);
    uint64_t r1 = glorp_splitmix64(rng);
    bool is_v6 = (idx % 3u) == 2u;
    bool has_vlan = (idx & 1u) != 0u;

    // Ethernet DST + SRC MAC
    for (int i = 0; i < 12; ++i) {
        buf[i] = (uint8_t)((r0 >> ((i & 7) * 8)) ^ (uint64_t)(i * 17));
    }
    size_t off = 12u;
    if (has_vlan) {
        buf[off++] = 0x81;
        buf[off++] = 0x00;
        uint16_t vlan = (uint16_t)((idx * 13u + 100u) & 0x0FFFu);
        buf[off++] = (uint8_t)(vlan >> 8);
        buf[off++] = (uint8_t)(vlan & 0xFFu);
    }

    if (!is_v6) {
        buf[off++] = 0x08;
        buf[off++] = 0x00;
        memset(buf + off, 0, 20);
        buf[off] = 0x45;
        uint16_t tot_len = (uint16_t)(40u + (r1 & 0xFFu));
        buf[off + 2] = (uint8_t)(tot_len >> 8);
        buf[off + 3] = (uint8_t)(tot_len & 0xFFu);
        buf[off + 8] = 64;
        buf[off + 9] = (idx & 2u) ? 17 : 6; // UDP or TCP
        // Src IP: 10.x.y.z, Dst IP: 192.168.x.y
        buf[off + 12] = 10;
        buf[off + 13] = (uint8_t)((r0 >> 8) & 0x1Fu);
        buf[off + 14] = (uint8_t)((r0 >> 16) & 0xFFu);
        buf[off + 15] = (uint8_t)(1u + ((r0 >> 24) & 0x3Fu));
        buf[off + 16] = 192;
        buf[off + 17] = 168;
        buf[off + 18] = (uint8_t)((r1 >> 8) & 0x0Fu);
        buf[off + 19] = (uint8_t)(10u + ((r1 >> 16) & 0x3Fu));
        off += 20u;
    } else {
        buf[off++] = 0x86;
        buf[off++] = 0xDD;
        memset(buf + off, 0, 40);
        buf[off] = 0x60;
        uint16_t plen = (uint16_t)(24u + (r1 & 0xFFu));
        buf[off + 4] = (uint8_t)(plen >> 8);
        buf[off + 5] = (uint8_t)(plen & 0xFFu);
        buf[off + 6] = (idx & 2u) ? 17 : 6;
        buf[off + 7] = 64;
        for (int k = 0; k < 16; ++k) {
            buf[off + 8 + k] = (uint8_t)((r0 >> ((k & 7) * 4)) + (uint64_t)k);
            buf[off + 24 + k] = (uint8_t)((r1 >> ((k & 7) * 4)) + (uint64_t)(k * 3));
        }
        buf[off + 8] = 0x20;
        buf[off + 9] = 0x01;
        buf[off + 24] = 0xfd;
        off += 40u;
    }

    // L4 ports + payload
    buf[off++] = (uint8_t)(0xC0 | ((r0 >> 32) & 0x3Fu));
    buf[off++] = (uint8_t)((r0 >> 40) & 0xFFu);
    buf[off++] = 0x01;
    buf[off++] = (uint8_t)((idx & 1u) ? 0xBB : 0x50); // 443 or 80
    size_t extra = 16u + (size_t)(r1 & 0x7Fu);
    for (size_t k = 0; k < extra; ++k) {
        buf[off + k] = (uint8_t)(r1 ^ (k * 31u));
    }
    return off + extra;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    RssEngine *eng = (RssEngine *)glorp_malloc(sizeof(RssEngine));
    uint8_t *pkt_buf = (uint8_t *)glorp_malloc(512);
    rss_init(eng, kDefaultRssKey);

    uint64_t rng = 0x5253535F544F4550ULL;
    uint64_t checksum = glorp_fnv1a64_init();

    FlowTuple batch[4];
    uint32_t pkt_sizes[4];
    uint32_t hashes[4];

    for (uint32_t iter = 0; iter < 16u; ++iter) {
        for (uint32_t g = 0; g < 64u; ++g) {
            for (uint32_t lane = 0; lane < 4u; ++lane) {
                uint32_t idx = iter * 256u + g * 4u + lane;
                size_t plen = build_synth_packet(pkt_buf, &rng, idx);
                pkt_sizes[lane] = (uint32_t)plen;
                if (parse_l2_l4_tuple(pkt_buf, plen, &batch[lane]) != 0) {
                    return 0xDEAD0001ULL;
                }
            }

            rss_toeplitz_simd4(eng, batch, hashes);

            for (uint32_t lane = 0; lane < 4u; ++lane) {
                // Cross-check SIMD4 lane hash against scalar LUT on first group of each iteration
                if (g == 0u) {
                    uint32_t scalar_h = rss_toeplitz_scalar(eng, batch[lane].tuple, batch[lane].tuple_len);
                    if (scalar_h != hashes[lane]) {
                        return 0xDEAD0002ULL | ((uint64_t)lane << 16);
                    }
                }
                uint8_t q = eng->reta[hashes[lane] & (RSS_RETA_SIZE - 1u)];
                eng->rx_counts[q]++;
                eng->rx_bytes[q] += pkt_sizes[lane];
                eng->rx_hash_xor[q] ^= (uint64_t)hashes[lane] | ((uint64_t)batch[lane].vlan_id << 32);
                // Sign-extend queue bias correction to exercise sign-ext cleanly
                int32_t signed_delta = (int8_t)(hashes[lane] & 0xFFu);
                checksum = glorp_fnv1a64_u64(checksum, (uint64_t)(int64_t)signed_delta ^ (uint64_t)hashes[lane]);
            }
        }
    }

    checksum ^= XXH64(eng->rx_counts, sizeof(eng->rx_counts), 0x77u);
    checksum ^= XXH64(eng->rx_bytes, sizeof(eng->rx_bytes), 0x88u);
    checksum ^= XXH64(eng->rx_hash_xor, sizeof(eng->rx_hash_xor), 0x99u);
    return checksum;
}
