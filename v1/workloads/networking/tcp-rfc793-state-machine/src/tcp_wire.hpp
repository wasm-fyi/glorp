#pragma once

#include "tcp_types.hpp"

namespace tcp {

// RFC 1071 TCP checksum over IPv4 pseudo-header + TCP segment
uint16_t compute_tcp_checksum(uint32_t src_ip, uint32_t dst_ip, const uint8_t* tcp_bytes, size_t tcp_len);

size_t encode_tcp_segment(
    const TcpSegment& seg,
    uint32_t src_ip,
    uint32_t dst_ip,
    uint8_t* out_buf,
    size_t max_len
);

bool decode_tcp_segment(
    const uint8_t* buf,
    size_t len,
    uint32_t src_ip,
    uint32_t dst_ip,
    TcpSegment& out_seg,
    bool verify_checksum = true
);

} // namespace tcp
