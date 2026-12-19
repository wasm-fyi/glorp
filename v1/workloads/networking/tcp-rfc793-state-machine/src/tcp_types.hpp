#pragma once

#include <stdint.h>
#include <stddef.h>

namespace tcp {

constexpr size_t MAX_SEG_PAYLOAD = 512;
constexpr size_t MAX_WIRE_SEG = 600;
constexpr size_t MAX_SACK_BLOCKS = 4;
constexpr size_t MAX_SACK_INTERVALS = 32;

// All 11 RFC 9293 (RFC 793) TCP connection states
enum class TcpState : uint8_t {
    CLOSED = 0,
    LISTEN = 1,
    SYN_SENT = 2,
    SYN_RECEIVED = 3,
    ESTABLISHED = 4,
    FIN_WAIT_1 = 5,
    FIN_WAIT_2 = 6,
    CLOSE_WAIT = 7,
    CLOSING = 8,
    LAST_ACK = 9,
    TIME_WAIT = 10,
};

enum TcpFlags : uint8_t {
    FLAG_FIN = 0x01,
    FLAG_SYN = 0x02,
    FLAG_RST = 0x04,
    FLAG_PSH = 0x08,
    FLAG_ACK = 0x10,
    FLAG_URG = 0x20,
};

enum TcpOptKind : uint8_t {
    OPT_EOL = 0,
    OPT_NOP = 1,
    OPT_MSS = 2,
    OPT_WSCALE = 3,
    OPT_SACK_PERM = 4,
    OPT_SACK = 5,
    OPT_TIMESTAMP = 8,
};

struct SackBlock {
    uint32_t left = 0;
    uint32_t right = 0;
};

struct TcpOptions {
    bool has_mss = false;
    uint16_t mss = 512;

    bool has_wscale = false;
    uint8_t wscale = 0;

    bool sack_permitted = false;

    uint8_t sack_count = 0;
    SackBlock sacks[MAX_SACK_BLOCKS]{};

    bool has_ts = false;
    uint32_t ts_val = 0;
    uint32_t ts_ecr = 0;
};

struct TcpSegment {
    uint16_t src_port = 0;
    uint16_t dst_port = 0;
    uint32_t seq = 0;
    uint32_t ack = 0;
    uint8_t flags = 0;
    uint16_t window = 65535;
    uint16_t urgent_ptr = 0;
    TcpOptions opts{};
    uint16_t payload_len = 0;
    uint8_t payload[MAX_SEG_PAYLOAD]{};

    uint32_t seg_len() const {
        uint32_t len = payload_len;
        if (flags & FLAG_SYN) len += 1;
        if (flags & FLAG_FIN) len += 1;
        return len;
    }
};

// RFC 9293 Section 3.3 32-bit modular sequence arithmetic
inline bool seq_lt(uint32_t a, uint32_t b) {
    return static_cast<int32_t>(a - b) < 0;
}

inline bool seq_leq(uint32_t a, uint32_t b) {
    return static_cast<int32_t>(a - b) <= 0;
}

inline bool seq_gt(uint32_t a, uint32_t b) {
    return static_cast<int32_t>(a - b) > 0;
}

inline bool seq_geq(uint32_t a, uint32_t b) {
    return static_cast<int32_t>(a - b) >= 0;
}

// True if x is in [a, b) modularly
inline bool seq_in_half_open(uint32_t x, uint32_t a, uint32_t b) {
    return (x - a) < (b - a);
}

inline uint16_t read_be16(const uint8_t* p) {
    return static_cast<uint16_t>((static_cast<uint16_t>(p[0]) << 8) | p[1]);
}

inline uint32_t read_be32(const uint8_t* p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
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

} // namespace tcp
