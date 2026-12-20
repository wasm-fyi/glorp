#ifndef GLORP_LZ4_CORPUS_H
#define GLORP_LZ4_CORPUS_H

#include <stdint.h>

/*
 * Deterministic generator for realistic structured telemetry log blocks
 * (JSON-like service metrics, distributed trace spans, and repeated field names,
 * mixed with high-entropy hex trace IDs and occasional RLE padding runs).
 */

static inline uint32_t corpus_xorshift32(uint32_t *state) {
    uint32_t x = *state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *state = x;
    return x;
}

static inline uint32_t append_str(uint8_t *buf, uint32_t pos, uint32_t cap, const char *s) {
    while (*s && pos < cap) {
        buf[pos++] = (uint8_t)*s++;
    }
    return pos;
}

static inline uint32_t append_u32(uint8_t *buf, uint32_t pos, uint32_t cap, uint32_t v) {
    char tmp[12];
    uint32_t n = 0;
    if (v == 0) {
        tmp[n++] = '0';
    } else {
        while (v > 0) {
            tmp[n++] = (char)('0' + (v % 10u));
            v /= 10u;
        }
    }
    while (n > 0 && pos < cap) {
        buf[pos++] = (uint8_t)tmp[--n];
    }
    return pos;
}

static inline uint32_t append_hex32(uint8_t *buf, uint32_t pos, uint32_t cap, uint32_t v) {
    static const char HEX[] = "0123456789abcdef";
    for (int i = 7; i >= 0 && pos < cap; --i) {
        buf[pos++] = (uint8_t)HEX[(v >> (uint32_t)(i * 4)) & 0xFu];
    }
    return pos;
}

static uint32_t generate_telemetry_block(uint8_t *buf, uint32_t cap, uint32_t block_id) {
    static const char *const SERVICES[8] = {
        "edge-router", "auth-gateway", "billing-ledger", "search-index",
        "media-transcode", "telemetry-ingest", "feature-store", "cache-proxy"
    };
    static const char *const REGIONS[4] = {
        "us-west-2", "us-east-1", "eu-central-1", "ap-northeast-1"
    };
    static const char *const LEVELS[4] = {
        "INFO", "WARN", "DEBUG", "ERROR"
    };
    static const char *const ENDPOINTS[6] = {
        "/v2/events/batch", "/v1/tokens/verify", "/v2/query/execute",
        "/v1/blobs/compact", "/v2/metrics/flush", "/v1/health/ready"
    };

    uint32_t rng = 0x9E3779B9u ^ (block_id * 0x85EBCA6Bu + 0x27D4EB2Fu);
    if (rng == 0) rng = 0x12345678u;

    uint32_t pos = 0;
    uint32_t ts = 1734500000u + block_id * 3600u;

    /* Emit structured telemetry NDJSON lines until buffer nears capacity. */
    uint32_t seq = 0;
    while (pos + 220u < cap) {
        uint32_t r1 = corpus_xorshift32(&rng);
        uint32_t r2 = corpus_xorshift32(&rng);
        uint32_t r3 = corpus_xorshift32(&rng);

        ts += (r1 & 7u) + 1u;
        uint32_t svc = (r1 >> 3) & 7u;
        uint32_t reg = (r1 >> 6) & 3u;
        uint32_t lvl = ((r1 >> 8) & 15u) == 0 ? 3u : (((r1 >> 8) & 7u) == 1 ? 1u : ((r1 >> 11) & 1u) * 2u);
        uint32_t ep = (r1 >> 12) % 6u;
        uint32_t status = (lvl == 3u) ? 503u : ((lvl == 1u) ? 429u : 200u);
        uint32_t lat_us = 120u + (r2 % 18500u);
        uint32_t bytes_out = 256u + ((r2 >> 16) % 32768u);

        pos = append_str(buf, pos, cap, "{\"ts\":");
        pos = append_u32(buf, pos, cap, ts);
        pos = append_str(buf, pos, cap, ",\"seq\":");
        pos = append_u32(buf, pos, cap, seq++);
        pos = append_str(buf, pos, cap, ",\"lvl\":\"");
        pos = append_str(buf, pos, cap, LEVELS[lvl]);
        pos = append_str(buf, pos, cap, "\",\"svc\":\"");
        pos = append_str(buf, pos, cap, SERVICES[svc]);
        pos = append_str(buf, pos, cap, "\",\"region\":\"");
        pos = append_str(buf, pos, cap, REGIONS[reg]);
        pos = append_str(buf, pos, cap, "\",\"path\":\"");
        pos = append_str(buf, pos, cap, ENDPOINTS[ep]);
        pos = append_str(buf, pos, cap, "\",\"status\":");
        pos = append_u32(buf, pos, cap, status);
        pos = append_str(buf, pos, cap, ",\"lat_us\":");
        pos = append_u32(buf, pos, cap, lat_us);
        pos = append_str(buf, pos, cap, ",\"bytes\":");
        pos = append_u32(buf, pos, cap, bytes_out);
        pos = append_str(buf, pos, cap, ",\"trace\":\"");
        pos = append_hex32(buf, pos, cap, r2 ^ (block_id * 0x10101u));
        pos = append_hex32(buf, pos, cap, r3);
        pos = append_str(buf, pos, cap, "\"");

        /* Periodically emit RLE-heavy separator/histogram bars to test overlapping LZ4 matches. */
        if ((seq & 15u) == 0u && pos + 64u < cap) {
            pos = append_str(buf, pos, cap, ",\"hist\":\"");
            uint32_t bars = 12u + (r3 & 31u);
            uint8_t ch = (uint8_t)((r3 & 32u) ? '#' : '=');
            for (uint32_t b = 0; b < bars && pos < cap; ++b) {
                buf[pos++] = ch;
            }
            pos = append_str(buf, pos, cap, "\"");
        }
        pos = append_str(buf, pos, cap, "}\n");
    }

    return pos;
}

#endif /* GLORP_LZ4_CORPUS_H */
