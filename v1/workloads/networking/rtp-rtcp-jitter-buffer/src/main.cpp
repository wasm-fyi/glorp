#include "glorp_shim.h"
#include "rtp_packet.hpp"
#include "rtcp_codec.hpp"
#include "jitter_buffer.hpp"
#include "xxhash.h"
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

namespace {

using namespace rtp;

struct InFlightNetPacket {
    bool active = false;
    uint64_t deliver_us = 0;
    size_t wire_len = 0;
    uint8_t wire[MAX_WIRE_PACKET]{};
};

bool run_known_answer_tests() {
    // 1. RTP wire encode/decode with 2 CSRCs, header extension, and 4-byte padding
    RtpPacket orig{};
    orig.padding = true;
    orig.padding_len = 4;
    orig.extension = true;
    orig.marker = true;
    orig.payload_type = 102;
    orig.seq = 65535;
    orig.timestamp = 0x12345678U;
    orig.ssrc = 0xCAFEBABEU;
    orig.csrc_count = 2;
    orig.csrc[0] = 0x11111111U;
    orig.csrc[1] = 0x22222222U;
    orig.ext_profile = 0xBEDE;
    orig.ext_word_count = 2;
    orig.ext_words[0] = 0x10AA5500U;
    orig.ext_words[1] = 0x20FF0011U;
    orig.payload_len = 13;
    for (uint16_t i = 0; i < orig.payload_len; i++) {
        orig.payload[i] = static_cast<uint8_t>(0xA0U + i);
    }

    uint8_t wire[MAX_WIRE_PACKET]{};
    size_t wlen = encode_rtp_packet(orig, wire, sizeof(wire));
    if (wlen != 12 + 8 + 12 + 13 + 4) return false;

    RtpPacket dec{};
    if (!decode_rtp_packet(wire, wlen, dec)) return false;
    if (dec.seq != 65535 || dec.timestamp != 0x12345678U || dec.ssrc != 0xCAFEBABEU) return false;
    if (!dec.marker || dec.csrc_count != 2 || dec.csrc[1] != 0x22222222U) return false;
    if (!dec.extension || dec.ext_profile != 0xBEDE || dec.ext_word_count != 2) return false;
    if (dec.payload_len != 13 || memcmp(dec.payload, orig.payload, 13) != 0) return false;

    // 2. Sequence wrap-around (65533 -> 2) and out-of-order reassembly
    JitterBuffer jb(0x1001, 0x2002, 90000);
    uint16_t seqs[6] = {65533, 65534, 65535, 0, 1, 2};
    uint16_t order[6] = {0, 2, 4, 3, 1, 5}; // 65533, 65535, 1, 0, 65534, 2
    for (int i = 0; i < 6; i++) {
        uint16_t s = seqs[order[i]];
        RtpPacket p{};
        p.ssrc = 0x2002;
        p.seq = s;
        p.timestamp = 90000 + static_cast<uint32_t>((s >= 65533 ? (s - 65533) : (s + 3)) * 3000);
        p.marker = true;
        p.payload_len = 8;
        p.payload[0] = static_cast<uint8_t>(s & 0xFFU);
        if (!jb.push_packet(p, 100000ULL + static_cast<uint64_t>(i) * 1000ULL)) {
            return false;
        }
    }

    PlayoutFrame frames[8]{};
    size_t played = jb.drain_ready_frames(300000ULL, frames, 8);
    if (played != 6) return false;
    for (size_t i = 0; i < 6; i++) {
        if (!frames[i].complete || frames[i].first_seq != seqs[i]) return false;
    }

    // 3. RFC 3550 fraction lost + RTCP SR/RR/SDES/NACK compound roundtrip
    RtcpCompound tx{};
    tx.has_sr = true;
    tx.sr.sender_ssrc = 0x2002;
    us_to_ntp(1500000ULL, tx.sr.ntp_msw, tx.sr.ntp_lsw);
    tx.sr.rtp_timestamp = 135000;
    tx.sr.packet_count = 100;
    tx.sr.octet_count = 48000;
    tx.has_sdes = true;
    tx.sdes.ssrc = 0x2002;
    memcpy(tx.sdes.cname, "sender@glorp", 12);
    tx.sdes.cname_len = 12;
    tx.has_nack = true;
    tx.nack.sender_ssrc = 0x1001;
    tx.nack.media_ssrc = 0x2002;
    uint16_t miss[4] = {100, 101, 104, 116};
    tx.nack.entry_count = build_nack_entries(miss, 4, tx.nack.entries, MAX_NACK_ENTRIES);
    if (tx.nack.entry_count != 1) return false; // PID=100, BLP covers +1,+4,+16

    uint8_t rtcp_wire[512]{};
    size_t rlen = encode_rtcp_compound(tx, rtcp_wire, sizeof(rtcp_wire));
    if (rlen == 0 || (rlen & 3U) != 0) return false;

    RtcpCompound rx{};
    if (!decode_rtcp_compound(rtcp_wire, rlen, rx)) return false;
    if (!rx.has_sr || !rx.has_sdes || !rx.has_nack) return false;

    uint16_t expanded[16]{};
    size_t ecnt = expand_nack_entries(rx.nack, expanded, 16);
    if (ecnt != 4 || expanded[0] != 100 || expanded[1] != 101 || expanded[2] != 104 || expanded[3] != 116) {
        return false;
    }

    // 4. RTT compact NTP check: LSR=0x00018000, DLSR=0x00004000 (0.25s), arrival=0x00020000 -> RTT=0x00004000 (0.25s)
    RtcpReportBlock rb{};
    rb.lsr = 0x00018000U;
    rb.dlsr = 0x00004000U;
    if (compute_rtcp_rtt_compact(0x00020000U, rb) != 0x00004000U) return false;

    return true;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    if (!run_known_answer_tests()) {
        return 0xDEAD0001ULL;
    }

    constexpr uint32_t SENDER_SSRC = 0x51A09001U;
    constexpr uint32_t RECEIVER_SSRC = 0x900151A0U;
    constexpr size_t NET_QUEUE_CAP = 64;

    JitterBuffer* jb = new JitterBuffer(RECEIVER_SSRC, SENDER_SSRC, 90000);
    InFlightNetPacket* netq = static_cast<InFlightNetPacket*>(glorp_calloc(NET_QUEUE_CAP, sizeof(InFlightNetPacket)));
    RtpPacket* tx_ring = static_cast<RtpPacket*>(glorp_calloc(256, sizeof(RtpPacket)));
    if (!jb || !netq || !tx_ring) return 0xDEAD0002ULL;

    XXH64_state_t* hasher = XXH64_createState();
    XXH64_reset(hasher, 0x3550458500000001ULL);

    uint64_t rng = 0x710B4E2391C5A011ULL;
    uint16_t seq = 65500; // Deliberately cross 16-bit wrap boundary during simulation
    uint32_t rtp_ts = 900000;
    uint32_t tx_pkts = 0;
    uint32_t tx_octets = 0;
    bool in_burst_loss = false;

    uint8_t frame_buf[2400]{};
    PlayoutFrame played_buf[16]{};

    // Simulate 160 video frames at 30fps (33333 us/frame) with network jitter, reordering, burst loss, NACK recovery
    for (uint32_t frame_idx = 0; frame_idx < 160; frame_idx++) {
        uint64_t now_us = static_cast<uint64_t>(frame_idx) * 33333ULL;

        // Synthesize frame payload (varies from 420B P-frame to 2100B keyframe)
        size_t flen = (frame_idx % 15 == 0)
            ? (1600 + static_cast<size_t>(glorp_splitmix64(&rng) % 600))
            : (420 + static_cast<size_t>(glorp_splitmix64(&rng) % 500));
        for (size_t i = 0; i < flen; i++) {
            frame_buf[i] = static_cast<uint8_t>((frame_idx * 31U + i * 17U) ^ (rng & 0xFFU));
        }

        RtpPacket pkts[8]{};
        size_t npkts = packetize_media_frame(frame_buf, flen, 700, SENDER_SSRC, 96, rtp_ts, seq, pkts, 8);
        rtp_ts += 3000; // 90kHz / 30fps

        // Transmit packets over simulated lossy/jittery channel
        for (size_t p = 0; p < npkts; p++) {
            tx_ring[pkts[p].seq & 255U] = pkts[p];
            tx_pkts++;
            tx_octets += pkts[p].payload_len;

            uint64_t r = glorp_splitmix64(&rng);
            // Gilbert-Elliott 2-state burst loss model
            if (!in_burst_loss) {
                if ((r % 100U) < 4U) in_burst_loss = true;
            } else {
                if ((r % 100U) < 60U) in_burst_loss = false;
            }
            if (in_burst_loss) {
                continue; // Dropped on first send
            }

            // Enqueue with variable network delay [4ms..38ms] causing occasional reordering
            uint64_t net_delay = 4000ULL + ((r >> 12) % 34000ULL);
            for (size_t q = 0; q < NET_QUEUE_CAP; q++) {
                if (!netq[q].active) {
                    size_t wlen = encode_rtp_packet(pkts[p], netq[q].wire, MAX_WIRE_PACKET);
                    if (wlen > 0) {
                        netq[q].active = true;
                        netq[q].deliver_us = now_us + net_delay;
                        netq[q].wire_len = wlen;
                    }
                    break;
                }
            }

            // Inject occasional network duplicate packet (2%)
            if (((r >> 24) % 50U) == 0U) {
                for (size_t q = 0; q < NET_QUEUE_CAP; q++) {
                    if (!netq[q].active) {
                        size_t wlen = encode_rtp_packet(pkts[p], netq[q].wire, MAX_WIRE_PACKET);
                        if (wlen > 0) {
                            netq[q].active = true;
                            netq[q].deliver_us = now_us + net_delay + 5000ULL;
                            netq[q].wire_len = wlen;
                        }
                        break;
                    }
                }
            }
        }

        // Deliver all packets whose arrival time <= now_us + 25ms
        uint64_t step_end_us = now_us + 25000ULL;
        // Sort delivery by deliver_us via repeated min-selection so arrival timestamps are monotonic-ish
        while (true) {
            size_t best_q = NET_QUEUE_CAP;
            uint64_t best_t = step_end_us + 1ULL;
            for (size_t q = 0; q < NET_QUEUE_CAP; q++) {
                if (netq[q].active && netq[q].deliver_us <= step_end_us && netq[q].deliver_us < best_t) {
                    best_t = netq[q].deliver_us;
                    best_q = q;
                }
            }
            if (best_q == NET_QUEUE_CAP) break;

            RtpPacket rx{};
            if (decode_rtp_packet(netq[best_q].wire, netq[best_q].wire_len, rx)) {
                jb->push_packet(rx, netq[best_q].deliver_us);
            }
            netq[best_q].active = false;
        }

        // Periodic RTCP SR (sender->receiver) and RR+NACK (receiver->sender) every 8 frames
        if ((frame_idx % 8U) == 7U) {
            RtcpCompound sr_pkt{};
            sr_pkt.has_sr = true;
            sr_pkt.sr.sender_ssrc = SENDER_SSRC;
            us_to_ntp(step_end_us, sr_pkt.sr.ntp_msw, sr_pkt.sr.ntp_lsw);
            sr_pkt.sr.rtp_timestamp = rtp_ts;
            sr_pkt.sr.packet_count = tx_pkts;
            sr_pkt.sr.octet_count = tx_octets;

            uint8_t sr_wire[256]{};
            size_t sr_len = encode_rtcp_compound(sr_pkt, sr_wire, sizeof(sr_wire));
            RtcpCompound sr_dec{};
            if (sr_len > 0 && decode_rtcp_compound(sr_wire, sr_len, sr_dec) && sr_dec.has_sr) {
                jb->on_rtcp_sr(sr_dec.sr, step_end_us + 6000ULL);
            }

            RtcpCompound fb_pkt{};
            jb->build_feedback(step_end_us + 8000ULL, fb_pkt, "rx@glorp.wasm");
            uint8_t fb_wire[512]{};
            size_t fb_len = encode_rtcp_compound(fb_pkt, fb_wire, sizeof(fb_wire));
            RtcpCompound fb_dec{};
            if (fb_len > 0 && decode_rtcp_compound(fb_wire, fb_len, fb_dec)) {
                XXH64_update(hasher, fb_wire, fb_len);
                if (fb_dec.has_rr && fb_dec.rr.report_count > 0) {
                    uint32_t c_ntp_msw = 0, c_ntp_lsw = 0;
                    us_to_ntp(step_end_us + 15000ULL, c_ntp_msw, c_ntp_lsw);
                    uint32_t rtt = compute_rtcp_rtt_compact(compact_ntp(c_ntp_msw, c_ntp_lsw), fb_dec.rr.reports[0]);
                    XXH64_update(hasher, &rtt, sizeof(rtt));
                }
                if (fb_dec.has_nack) {
                    uint16_t retx[64]{};
                    size_t n_retx = expand_nack_entries(fb_dec.nack, retx, 64);
                    // Retransmit up to 8 missing packets from tx_ring
                    for (size_t k = 0; k < n_retx && k < 8; k++) {
                        uint16_t rseq = retx[k];
                        const RtpPacket& tp = tx_ring[rseq & 255U];
                        if (tp.seq == rseq) {
                            uint8_t wbuf[MAX_WIRE_PACKET]{};
                            size_t wl = encode_rtp_packet(tp, wbuf, sizeof(wbuf));
                            RtpPacket rp{};
                            if (wl > 0 && decode_rtp_packet(wbuf, wl, rp)) {
                                jb->push_packet(rp, step_end_us + 16000ULL + static_cast<uint64_t>(k) * 200ULL);
                            }
                        }
                    }
                }
            }
        }

        // Drain playout frames
        size_t nplayed = jb->drain_ready_frames(step_end_us + 20000ULL, played_buf, 16);
        for (size_t i = 0; i < nplayed; i++) {
            XXH64_update(hasher, &played_buf[i].frame_digest, sizeof(uint64_t));
            XXH64_update(hasher, &played_buf[i].total_bytes, sizeof(uint32_t));
        }
    }

    // Final flush
    size_t tail = jb->drain_ready_frames(160ULL * 33333ULL + 500000ULL, played_buf, 16);
    for (size_t i = 0; i < tail; i++) {
        XXH64_update(hasher, &played_buf[i].frame_digest, sizeof(uint64_t));
    }

    const JitterStats& st = jb->stats();
    XXH64_update(hasher, &st.packets_received, sizeof(uint32_t));
    XXH64_update(hasher, &st.packets_duplicate, sizeof(uint32_t));
    XXH64_update(hasher, &st.packets_reordered, sizeof(uint32_t));
    XXH64_update(hasher, &st.frames_played, sizeof(uint32_t));
    XXH64_update(hasher, &st.target_delay_us, sizeof(uint32_t));

    if (st.frames_played < 100 || st.packets_received < 150) {
        return 0xDEAD0003ULL;
    }

    return XXH64_digest(hasher);
}
