#include "jitter_buffer.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace rtp {

JitterBuffer::JitterBuffer(uint32_t local_ssrc, uint32_t remote_ssrc, uint32_t clock_rate_hz)
    : local_ssrc_(local_ssrc), remote_ssrc_(remote_ssrc), clock_rate_hz_(clock_rate_hz) {
    reset();
}

void JitterBuffer::reset() {
    for (size_t i = 0; i < RING_CAPACITY; i++) {
        ring_[i] = FrameSlot{};
    }
    stats_ = JitterStats{};
    next_playout_seq_ = 0;
    has_playout_seq_ = false;
    last_playout_us_ = 0;
}

void JitterBuffer::update_rfc3550_stats(const RtpPacket& pkt, uint64_t arrival_us) {
    uint16_t seq = pkt.seq;
    if (!stats_.initialized) {
        stats_.initialized = true;
        stats_.base_seq = seq;
        stats_.max_seq = seq;
        stats_.first_arrival_us = arrival_us;
        stats_.first_rtp_ts = pkt.timestamp;
    } else {
        uint16_t udelta = static_cast<uint16_t>(seq - stats_.max_seq);
        if (udelta < 32768U) {
            if (seq < stats_.max_seq) {
                stats_.cycles += 65536U;
            }
            stats_.max_seq = seq;
        } else {
            // Out-of-order arrival behind max_seq
            stats_.packets_reordered++;
        }
    }

    // RFC 3550 Appendix A.8 interarrival jitter
    uint64_t arrival_rtp = (arrival_us * static_cast<uint64_t>(clock_rate_hz_)) / 1000000ULL;
    uint32_t transit = static_cast<uint32_t>(arrival_rtp) - pkt.timestamp;
    if (stats_.packets_received > 0) {
        int32_t d = static_cast<int32_t>(transit - stats_.transit_prev);
        if (d < 0) d = -d;
        // J(i) = J(i-1) + (|D| - J(i-1)) / 16  =>  Q4: jitter_q4 += d - (jitter_q4 >> 4)
        stats_.jitter_q4 = stats_.jitter_q4 + static_cast<uint32_t>(d) - (stats_.jitter_q4 >> 4);
    }
    stats_.transit_prev = transit;

    // Clock skew estimate between sender RTP clock and receiver arrival clock
    uint64_t elapsed_rx_us = arrival_us - stats_.first_arrival_us;
    uint64_t elapsed_tx_ticks = static_cast<uint32_t>(pkt.timestamp - stats_.first_rtp_ts);
    uint64_t elapsed_tx_us = (elapsed_tx_ticks * 1000000ULL) / static_cast<uint64_t>(clock_rate_hz_);
    int32_t skew_sample = static_cast<int32_t>(static_cast<int64_t>(elapsed_rx_us) - static_cast<int64_t>(elapsed_tx_us));
    stats_.skew_ewma_us = stats_.skew_ewma_us + ((skew_sample - stats_.skew_ewma_us) / 16);

    // Adaptive playout delay = 2 * jitter_us + skew compensation, clamped
    uint32_t jitter_ticks = stats_.jitter_q4 >> 4;
    uint32_t jitter_us = static_cast<uint32_t>((static_cast<uint64_t>(jitter_ticks) * 1000000ULL) / static_cast<uint64_t>(clock_rate_hz_));
    uint32_t raw_target = 15000U + jitter_us * 3U;
    if (raw_target < stats_.min_delay_us) raw_target = stats_.min_delay_us;
    if (raw_target > stats_.max_delay_us) raw_target = stats_.max_delay_us;
    // Smooth adaptation
    stats_.target_delay_us = (stats_.target_delay_us * 7U + raw_target) / 8U;

    stats_.packets_received++;
}

bool JitterBuffer::push_packet(const RtpPacket& pkt, uint64_t arrival_us) {
    if (pkt.ssrc != remote_ssrc_) return false;

    if (!has_playout_seq_) {
        has_playout_seq_ = true;
        next_playout_seq_ = pkt.seq;
        last_playout_us_ = arrival_us;
    }

    int32_t ahead = seq_diff(pkt.seq, next_playout_seq_);
    if (ahead < 0) {
        stats_.packets_late_dropped++;
        return false;
    }
    if (ahead >= static_cast<int32_t>(RING_CAPACITY)) {
        // Buffer jump / large gap: advance playout cursor to keep window bounded
        uint16_t new_start = static_cast<uint16_t>(pkt.seq - static_cast<uint16_t>(RING_CAPACITY / 2));
        while (seq_lt(next_playout_seq_, new_start)) {
            ring_[next_playout_seq_ & (RING_CAPACITY - 1)].occupied = false;
            next_playout_seq_++;
            stats_.packets_concealed++;
        }
    }

    size_t idx = static_cast<size_t>(pkt.seq) & (RING_CAPACITY - 1);
    FrameSlot& slot = ring_[idx];
    if (slot.occupied && slot.seq == pkt.seq) {
        stats_.packets_duplicate++;
        return false;
    }

    update_rfc3550_stats(pkt, arrival_us);

    slot.occupied = true;
    slot.seq = pkt.seq;
    slot.timestamp = pkt.timestamp;
    slot.marker = pkt.marker;
    slot.arrival_us = arrival_us;
    slot.payload_len = pkt.payload_len;
    slot.payload_digest = pkt.payload_hash();
    return true;
}

bool JitterBuffer::try_assemble_from(uint16_t start_seq, uint64_t now_us, PlayoutFrame& out_frame, uint16_t& next_seq_out) {
    const FrameSlot& first = ring_[start_seq & (RING_CAPACITY - 1)];
    if (!first.occupied || first.seq != start_seq) {
        return false;
    }

    uint32_t target_ts = first.timestamp;
    uint64_t digest = glorp_fnv1a64_init();
    uint32_t total_bytes = 0;
    uint16_t pkt_count = 0;
    uint16_t cur = start_seq;
    bool complete = false;

    for (size_t step = 0; step < RING_CAPACITY; step++) {
        const FrameSlot& s = ring_[cur & (RING_CAPACITY - 1)];
        if (!s.occupied || s.seq != cur) {
            // Gap inside frame: wait unless adaptive playout deadline has elapsed
            if (now_us >= first.arrival_us + stats_.target_delay_us) {
                complete = false;
                break;
            }
            return false;
        }
        if (s.timestamp != target_ts) {
            // Timestamp changed without marker bit on previous packet
            complete = (pkt_count > 0);
            break;
        }
        digest = glorp_fnv1a64_u64(digest, s.payload_digest);
        total_bytes += s.payload_len;
        pkt_count++;
        cur++;
        if (s.marker) {
            complete = true;
            break;
        }
    }

    if (!complete && now_us < first.arrival_us + stats_.target_delay_us) {
        return false;
    }

    // Consume assembled slots
    uint16_t clear_seq = start_seq;
    while (clear_seq != cur) {
        ring_[clear_seq & (RING_CAPACITY - 1)].occupied = false;
        clear_seq++;
    }

    out_frame = PlayoutFrame{};
    out_frame.rtp_timestamp = target_ts;
    out_frame.first_seq = start_seq;
    out_frame.last_seq = static_cast<uint16_t>(cur - 1);
    out_frame.packet_count = pkt_count;
    out_frame.total_bytes = total_bytes;
    out_frame.complete = complete;
    out_frame.concealed = !complete;
    out_frame.frame_digest = digest;
    next_seq_out = cur;
    return true;
}

size_t JitterBuffer::drain_ready_frames(uint64_t now_us, PlayoutFrame* out_frames, size_t max_frames) {
    if (!has_playout_seq_ || !out_frames || max_frames == 0) return 0;

    size_t drained = 0;
    while (drained < max_frames) {
        FrameSlot& head = ring_[next_playout_seq_ & (RING_CAPACITY - 1)];
        if (head.occupied && head.seq == next_playout_seq_) {
            // Wait for jitter buffer target delay on first packet unless enough buffered ahead
            if (now_us < head.arrival_us + (stats_.target_delay_us / 2U)) {
                break;
            }
            PlayoutFrame frame{};
            uint16_t next_seq = next_playout_seq_;
            if (!try_assemble_from(next_playout_seq_, now_us, frame, next_seq)) {
                break;
            }
            next_playout_seq_ = next_seq;
            last_playout_us_ = now_us;
            stats_.frames_played++;
            if (!frame.complete) stats_.frames_incomplete++;
            out_frames[drained++] = frame;
        } else {
            // Missing head sequence: check if a future packet has waited past target_delay_us
            bool future_ready = false;
            for (uint16_t off = 1; off < 32; off++) {
                uint16_t cand = static_cast<uint16_t>(next_playout_seq_ + off);
                const FrameSlot& fs = ring_[cand & (RING_CAPACITY - 1)];
                if (fs.occupied && fs.seq == cand && now_us >= fs.arrival_us + stats_.target_delay_us) {
                    future_ready = true;
                    break;
                }
            }
            if (!future_ready) break;

            // Conceal missing packet
            PlayoutFrame plc{};
            plc.first_seq = next_playout_seq_;
            plc.last_seq = next_playout_seq_;
            plc.concealed = true;
            plc.complete = false;
            plc.frame_digest = 0x504C430000000000ULL ^ static_cast<uint64_t>(next_playout_seq_);
            out_frames[drained++] = plc;
            next_playout_seq_++;
            stats_.packets_concealed++;
        }
    }
    return drained;
}

void JitterBuffer::on_rtcp_sr(const RtcpSenderReport& sr, uint64_t arrival_us) {
    if (sr.sender_ssrc != remote_ssrc_) return;
    stats_.last_sr_compact_ntp = compact_ntp(sr.ntp_msw, sr.ntp_lsw);
    stats_.last_sr_arrival_us = arrival_us;
}

void JitterBuffer::build_feedback(uint64_t now_us, RtcpCompound& out_rtcp, const char* cname) {
    out_rtcp = RtcpCompound{};
    out_rtcp.has_rr = true;
    out_rtcp.rr.sender_ssrc = local_ssrc_;
    out_rtcp.rr.report_count = 1;

    RtcpReportBlock& rb = out_rtcp.rr.reports[0];
    rb.ssrc = remote_ssrc_;

    if (stats_.initialized) {
        uint32_t ext_max = stats_.cycles + static_cast<uint32_t>(stats_.max_seq);
        uint32_t expected = ext_max - static_cast<uint32_t>(stats_.base_seq) + 1U;
        int32_t lost = static_cast<int32_t>(expected) - static_cast<int32_t>(stats_.packets_received);
        if (lost > 0x7FFFFF) lost = 0x7FFFFF;
        if (lost < -0x800000) lost = -0x800000;

        uint32_t expected_interval = expected - stats_.expected_prior;
        stats_.expected_prior = expected;
        uint32_t received_interval = stats_.packets_received - stats_.received_prior;
        stats_.received_prior = stats_.packets_received;
        int32_t lost_interval = static_cast<int32_t>(expected_interval) - static_cast<int32_t>(received_interval);
        uint8_t frac = 0;
        if (expected_interval > 0 && lost_interval > 0) {
            frac = static_cast<uint8_t>((static_cast<uint32_t>(lost_interval) * 256U) / expected_interval);
        }

        rb.fraction_lost = frac;
        rb.cumulative_lost = lost;
        rb.extended_highest_seq = ext_max;
        rb.jitter = stats_.jitter_q4 >> 4;
    }

    if (stats_.last_sr_compact_ntp != 0) {
        rb.lsr = stats_.last_sr_compact_ntp;
        uint64_t delta_us = (now_us >= stats_.last_sr_arrival_us) ? (now_us - stats_.last_sr_arrival_us) : 0ULL;
        rb.dlsr = static_cast<uint32_t>((delta_us * 65536ULL) / 1000000ULL);
    }

    if (cname) {
        out_rtcp.has_sdes = true;
        out_rtcp.sdes.ssrc = local_ssrc_;
        size_t clen = strlen(cname);
        if (clen > MAX_SDES_TEXT) clen = MAX_SDES_TEXT;
        out_rtcp.sdes.cname_len = static_cast<uint8_t>(clen);
        memcpy(out_rtcp.sdes.cname, cname, clen);
    }

    // Collect missing sequences between next_playout_seq_ and max_seq for Generic NACK
    if (has_playout_seq_ && stats_.initialized && seq_lt(next_playout_seq_, stats_.max_seq)) {
        uint16_t missing[64];
        size_t mcount = 0;
        uint16_t cur = next_playout_seq_;
        for (size_t step = 0; step < 64 && seq_lt(cur, stats_.max_seq); step++) {
            const FrameSlot& s = ring_[cur & (RING_CAPACITY - 1)];
            if (!s.occupied || s.seq != cur) {
                missing[mcount++] = cur;
            }
            cur++;
        }
        if (mcount > 0) {
            uint8_t nentries = build_nack_entries(missing, mcount, out_rtcp.nack.entries, MAX_NACK_ENTRIES);
            if (nentries > 0) {
                out_rtcp.has_nack = true;
                out_rtcp.nack.sender_ssrc = local_ssrc_;
                out_rtcp.nack.media_ssrc = remote_ssrc_;
                out_rtcp.nack.entry_count = nentries;
                stats_.nacks_generated += static_cast<uint32_t>(mcount);
            }
        }
    }
}

} // namespace rtp
