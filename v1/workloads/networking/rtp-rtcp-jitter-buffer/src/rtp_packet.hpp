#pragma once

#include "rtp_types.hpp"

namespace rtp {

struct RtpPacket {
    uint8_t version = RTP_VERSION;
    bool padding = false;
    bool extension = false;
    bool marker = false;
    uint8_t payload_type = 96;
    uint16_t seq = 0;
    uint32_t timestamp = 0;
    uint32_t ssrc = 0;

    uint8_t csrc_count = 0;
    uint32_t csrc[MAX_CSRC_COUNT]{};

    uint16_t ext_profile = 0;
    uint16_t ext_word_count = 0;
    uint32_t ext_words[MAX_EXT_WORDS]{};

    uint8_t padding_len = 0;
    uint16_t payload_len = 0;
    uint8_t payload[MAX_PAYLOAD_BYTES]{};

    uint64_t payload_hash() const;
};

// Returns encoded byte length, or 0 on error.
size_t encode_rtp_packet(const RtpPacket& pkt, uint8_t* out_buf, size_t max_len);

// Returns true if decoded cleanly per RFC 3550 Section 5.1.
bool decode_rtp_packet(const uint8_t* buf, size_t len, RtpPacket& out_pkt);

// Packetizes a media frame into 1..N RTP packets honoring MTU payload limit.
size_t packetize_media_frame(
    const uint8_t* frame_data,
    size_t frame_len,
    size_t max_payload_per_pkt,
    uint32_t ssrc,
    uint8_t payload_type,
    uint32_t rtp_timestamp,
    uint16_t& inout_seq,
    RtpPacket* out_pkts,
    size_t max_pkts
);

} // namespace rtp
