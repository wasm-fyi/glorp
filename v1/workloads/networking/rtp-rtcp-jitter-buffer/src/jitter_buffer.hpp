#pragma once

#include "rtp_packet.hpp"
#include "rtcp_codec.hpp"

namespace rtp {

constexpr size_t RING_CAPACITY = 256; // Power of 2 sequence-indexed circular buffer

struct FrameSlot {
    bool occupied = false;
    uint16_t seq = 0;
    uint32_t timestamp = 0;
    bool marker = false;
    uint64_t arrival_us = 0;
    uint16_t payload_len = 0;
    uint64_t payload_digest = 0;
};

struct PlayoutFrame {
    uint32_t rtp_timestamp = 0;
    uint16_t first_seq = 0;
    uint16_t last_seq = 0;
    uint16_t packet_count = 0;
    uint32_t total_bytes = 0;
    bool complete = false;
    bool concealed = false;
    uint64_t frame_digest = 0;
};

struct JitterStats {
    uint32_t packets_received = 0;
    uint32_t packets_duplicate = 0;
    uint32_t packets_late_dropped = 0;
    uint32_t packets_reordered = 0;
    uint32_t packets_concealed = 0;
    uint32_t frames_played = 0;
    uint32_t frames_incomplete = 0;
    uint32_t nacks_generated = 0;

    // RFC 3550 Appendix A.3/A.8 state
    bool initialized = false;
    uint16_t base_seq = 0;
    uint16_t max_seq = 0;
    uint32_t cycles = 0;
    uint32_t expected_prior = 0;
    uint32_t received_prior = 0;
    uint32_t transit_prev = 0;
    uint32_t jitter_q4 = 0; // J * 16 fixed point per RFC 3550 A.8

    // Adaptive playout delay in microseconds
    uint32_t target_delay_us = 30000;
    uint32_t min_delay_us = 10000;
    uint32_t max_delay_us = 200000;
    int32_t skew_ewma_us = 0;
    uint64_t first_arrival_us = 0;
    uint32_t first_rtp_ts = 0;

    // RTCP SR tracking for LSR/DLSR
    uint32_t last_sr_compact_ntp = 0;
    uint64_t last_sr_arrival_us = 0;
};

class JitterBuffer {
public:
    JitterBuffer(uint32_t local_ssrc, uint32_t remote_ssrc, uint32_t clock_rate_hz);

    void reset();

    // Inserts decoded RTP packet into sequence-indexed circular buffer.
    // Returns true if accepted, false if duplicate/late/wrong SSRC.
    bool push_packet(const RtpPacket& pkt, uint64_t arrival_us);

    // Advances playout clock and pops all ready frames into out_frames.
    size_t drain_ready_frames(uint64_t now_us, PlayoutFrame* out_frames, size_t max_frames);

    // Records incoming RTCP SR for LSR/DLSR computation.
    void on_rtcp_sr(const RtcpSenderReport& sr, uint64_t arrival_us);

    // Generates RFC 3550 Receiver Report block and optional RFC 4585 NACK entries.
    void build_feedback(uint64_t now_us, RtcpCompound& out_rtcp, const char* cname);

    const JitterStats& stats() const { return stats_; }
    uint32_t clock_rate() const { return clock_rate_hz_; }

private:
    bool try_assemble_from(uint16_t start_seq, uint64_t now_us, PlayoutFrame& out_frame, uint16_t& next_seq_out);
    void update_rfc3550_stats(const RtpPacket& pkt, uint64_t arrival_us);

    uint32_t local_ssrc_;
    uint32_t remote_ssrc_;
    uint32_t clock_rate_hz_;

    uint16_t next_playout_seq_ = 0;
    bool has_playout_seq_ = false;
    uint64_t last_playout_us_ = 0;

    FrameSlot ring_[RING_CAPACITY]{};
    JitterStats stats_{};
};

} // namespace rtp
