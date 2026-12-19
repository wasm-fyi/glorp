#pragma once

#include <stdint.h>
#include <stddef.h>

namespace rtp {

constexpr uint8_t RTP_VERSION = 2;
constexpr size_t MAX_CSRC_COUNT = 15;
constexpr size_t MAX_EXT_WORDS = 16;
constexpr size_t MAX_PAYLOAD_BYTES = 1400;
constexpr size_t MAX_WIRE_PACKET = 1500;
constexpr size_t MAX_RTCP_BLOCKS = 8;
constexpr size_t MAX_NACK_ENTRIES = 16;
constexpr size_t MAX_SDES_TEXT = 64;

enum class RtcpType : uint8_t {
    SR = 200,
    RR = 201,
    SDES = 202,
    BYE = 203,
    APP = 204,
    RTPFB = 205,
    PSFB = 206,
};

enum class RtpfbFmt : uint8_t {
    NACK = 1,
};

enum class SdesType : uint8_t {
    END = 0,
    CNAME = 1,
    NAME = 2,
    EMAIL = 3,
    TOOL = 6,
};

// Big-endian network wire helpers
inline uint16_t read_be16(const uint8_t* p) {
    return static_cast<uint16_t>((static_cast<uint16_t>(p[0]) << 8) |
                                 static_cast<uint16_t>(p[1]));
}

inline uint32_t read_be32(const uint8_t* p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
}

inline int32_t read_be24_signed(const uint8_t* p) {
    uint32_t raw = (static_cast<uint32_t>(p[0]) << 16) |
                   (static_cast<uint32_t>(p[1]) << 8) |
                   static_cast<uint32_t>(p[2]);
    if (raw & 0x800000U) {
        raw |= 0xFF000000U;
    }
    return static_cast<int32_t>(raw);
}

inline void write_be16(uint8_t* p, uint16_t v) {
    p[0] = static_cast<uint8_t>((v >> 8) & 0xFFU);
    p[1] = static_cast<uint8_t>(v & 0xFFU);
}

inline void write_be32(uint8_t* p, uint32_t v) {
    p[0] = static_cast<uint8_t>((v >> 24) & 0xFFU);
    p[1] = static_cast<uint8_t>((v >> 16) & 0xFFU);
    p[2] = static_cast<uint8_t>((v >> 8) & 0xFFU);
    p[3] = static_cast<uint8_t>(v & 0xFFU);
}

inline void write_be24(uint8_t* p, int32_t v) {
    uint32_t u = static_cast<uint32_t>(v) & 0xFFFFFFU;
    p[0] = static_cast<uint8_t>((u >> 16) & 0xFFU);
    p[1] = static_cast<uint8_t>((u >> 8) & 0xFFU);
    p[2] = static_cast<uint8_t>(u & 0xFFU);
}

// RFC 3550 / RFC 1982 16-bit modular sequence comparisons
inline bool seq_lt(uint16_t a, uint16_t b) {
    return static_cast<int16_t>(a - b) < 0;
}

inline bool seq_leq(uint16_t a, uint16_t b) {
    return static_cast<int16_t>(a - b) <= 0;
}

inline bool seq_gt(uint16_t a, uint16_t b) {
    return static_cast<int16_t>(a - b) > 0;
}

inline int32_t seq_diff(uint16_t a, uint16_t b) {
    return static_cast<int32_t>(static_cast<int16_t>(a - b));
}

// Compact 32-bit NTP timestamp (middle 32 bits of 64-bit NTP: 16s . 16frac)
inline uint32_t compact_ntp(uint32_t ntp_msw, uint32_t ntp_lsw) {
    return ((ntp_msw & 0xFFFFU) << 16) | ((ntp_lsw >> 16) & 0xFFFFU);
}

inline void us_to_ntp(uint64_t time_us, uint32_t& out_msw, uint32_t& out_lsw) {
    uint32_t secs = static_cast<uint32_t>(time_us / 1000000ULL);
    uint64_t rem_us = time_us % 1000000ULL;
    // frac = rem_us * 2^32 / 1_000_000
    uint32_t frac = static_cast<uint32_t>((rem_us << 32) / 1000000ULL);
    out_msw = secs + 2208988800U; // Unix->NTP epoch offset
    out_lsw = frac;
}

} // namespace rtp
