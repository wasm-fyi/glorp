#pragma once

#include <stdint.h>

namespace corpus {

constexpr uint32_t MAX_BLOCK_LEN = 12288;

static inline uint32_t splitmix32(uint32_t s) {
    uint32_t z = s + 0x9E3779B9u;
    z = (z ^ (z >> 16)) * 0x85EBCA6Bu;
    z = (z ^ (z >> 13)) * 0xC2B2AE35u;
    return z ^ (z >> 16);
}

inline uint32_t generate_block(uint32_t profile, uint8_t* dst) {
    if (profile == 0) {
        // Structured HTTP/JSON telemetry records (high match density)
        static constexpr char tmpl[] =
            "GET /v1/metrics?host=srv-09&dc=iad&cpu=47&mem=62 HTTP/1.1\r\n"
            "X-Trace: 0000111122223333\r\n\r\n";
        constexpr uint32_t tlen = sizeof(tmpl) - 1;
        uint32_t rng = 0xCAFE1234u;
        constexpr uint32_t len = 8192;
        for (uint32_t i = 0; i < len; ++i) {
            uint8_t c = static_cast<uint8_t>(tmpl[i % tlen]);
            if (c >= '0' && c <= '9' && (i % 13u) == 0u) {
                rng = splitmix32(rng);
                c = static_cast<uint8_t>('0' + (rng % 10u));
            }
            dst[i] = c;
        }
        return len;
    } else if (profile == 1) {
        // Long-distance 8KB-window matches + overlapping RLE runs (len > 264)
        constexpr uint32_t len = 12288;
        uint32_t rng = 0x87654321u;
        for (uint32_t i = 0; i < len; ++i) {
            if (i < 512) {
                dst[i] = 0x7Eu; // Long RLE run testing MAX_REF=264 clamping
            } else if (i < 4096) {
                rng = splitmix32(rng);
                dst[i] = static_cast<uint8_t>(rng & 0x1Fu);
            } else if (i < 8192) {
                // Repeat data from ~4KB ago with periodic mutations
                dst[i] = ((i & 63u) == 0u) ? 0xFFu : dst[i - 3500u];
            } else {
                // Repeat data near edge of 8KB window (distance ~8000)
                dst[i] = ((i & 127u) == 0u) ? 0xAAu : dst[i - 7900u];
            }
        }
        return len;
    } else if (profile == 2) {
        // Mixed sparse text & binary frames
        constexpr uint32_t len = 6144;
        uint32_t rng = 0x42424242u;
        for (uint32_t i = 0; i < len; ++i) {
            if ((i & 255u) < 48u) {
                dst[i] = static_cast<uint8_t>(0x30u + (i & 7u));
            } else {
                rng = splitmix32(rng);
                dst[i] = static_cast<uint8_t>((rng >> 12) & 0x3Fu);
            }
        }
        return len;
    } else {
        // Incompressible pseudo-random block for early bailout verification
        constexpr uint32_t len = 4096;
        uint32_t rng = 0xDEADBEEFu;
        for (uint32_t i = 0; i < len; ++i) {
            rng = splitmix32(rng);
            dst[i] = static_cast<uint8_t>(rng ^ (rng >> 11));
        }
        return len;
    }
}

} // namespace corpus
