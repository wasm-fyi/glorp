#pragma once

#include "rtp_types.hpp"

namespace rtp {

struct RtcpReportBlock {
    uint32_t ssrc = 0;
    uint8_t fraction_lost = 0;
    int32_t cumulative_lost = 0; // 24-bit signed
    uint32_t extended_highest_seq = 0;
    uint32_t jitter = 0;
    uint32_t lsr = 0;
    uint32_t dlsr = 0;
};

struct RtcpSenderReport {
    uint32_t sender_ssrc = 0;
    uint32_t ntp_msw = 0;
    uint32_t ntp_lsw = 0;
    uint32_t rtp_timestamp = 0;
    uint32_t packet_count = 0;
    uint32_t octet_count = 0;
    uint8_t report_count = 0;
    RtcpReportBlock reports[MAX_RTCP_BLOCKS]{};
};

struct RtcpReceiverReport {
    uint32_t sender_ssrc = 0;
    uint8_t report_count = 0;
    RtcpReportBlock reports[MAX_RTCP_BLOCKS]{};
};

struct RtcpSdesPacket {
    uint32_t ssrc = 0;
    uint8_t cname_len = 0;
    char cname[MAX_SDES_TEXT]{};
};

struct RtcpNackEntry {
    uint16_t pid = 0;
    uint16_t blp = 0;
};

struct RtcpNackPacket {
    uint32_t sender_ssrc = 0;
    uint32_t media_ssrc = 0;
    uint8_t entry_count = 0;
    RtcpNackEntry entries[MAX_NACK_ENTRIES]{};
};

struct RtcpByePacket {
    uint32_t ssrc = 0;
};

struct RtcpCompound {
    bool has_sr = false;
    RtcpSenderReport sr{};

    bool has_rr = false;
    RtcpReceiverReport rr{};

    bool has_sdes = false;
    RtcpSdesPacket sdes{};

    bool has_nack = false;
    RtcpNackPacket nack{};

    bool has_bye = false;
    RtcpByePacket bye{};
};

// Encodes compound RTCP packet (SR/RR + optional SDES + optional NACK + optional BYE).
size_t encode_rtcp_compound(const RtcpCompound& c, uint8_t* out_buf, size_t max_len);

// Decodes compound RTCP packet and validates 32-bit length alignment & RFC 3550 header fields.
bool decode_rtcp_compound(const uint8_t* buf, size_t len, RtcpCompound& out_c);

// Builds RFC 4585 NACK PID/BLP entries from a sorted or unsorted list of missing sequence numbers.
uint8_t build_nack_entries(const uint16_t* missing_seqs, size_t count, RtcpNackEntry* out_entries, size_t max_entries);

// Expands RFC 4585 NACK entries back into individual missing sequence numbers.
size_t expand_nack_entries(const RtcpNackPacket& nack, uint16_t* out_seqs, size_t max_seqs);

// Computes RTT in compact NTP 1/65536s units (returns 0 if LSR is 0 or invalid).
uint32_t compute_rtcp_rtt_compact(uint32_t arrival_compact_ntp, const RtcpReportBlock& rb);

} // namespace rtp
