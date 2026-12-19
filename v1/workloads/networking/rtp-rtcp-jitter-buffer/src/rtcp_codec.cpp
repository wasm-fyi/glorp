#include "rtcp_codec.hpp"
#include <string.h>

namespace rtp {

namespace {

void write_report_block(uint8_t* p, const RtcpReportBlock& rb) {
    write_be32(p + 0, rb.ssrc);
    p[4] = rb.fraction_lost;
    write_be24(p + 5, rb.cumulative_lost);
    write_be32(p + 8, rb.extended_highest_seq);
    write_be32(p + 12, rb.jitter);
    write_be32(p + 16, rb.lsr);
    write_be32(p + 20, rb.dlsr);
}

void read_report_block(const uint8_t* p, RtcpReportBlock& rb) {
    rb.ssrc = read_be32(p + 0);
    rb.fraction_lost = p[4];
    rb.cumulative_lost = read_be24_signed(p + 5);
    rb.extended_highest_seq = read_be32(p + 8);
    rb.jitter = read_be32(p + 12);
    rb.lsr = read_be32(p + 16);
    rb.dlsr = read_be32(p + 20);
}

void write_rtcp_hdr(uint8_t* p, uint8_t rc_or_fmt, uint8_t pt, uint16_t words_minus_one) {
    p[0] = static_cast<uint8_t>((RTP_VERSION << 6) | (rc_or_fmt & 0x1FU));
    p[1] = pt;
    write_be16(p + 2, words_minus_one);
}

} // namespace

size_t encode_rtcp_compound(const RtcpCompound& c, uint8_t* out_buf, size_t max_len) {
    if (!out_buf) return 0;
    size_t off = 0;

    if (c.has_sr) {
        uint8_t rc = c.sr.report_count;
        if (rc > MAX_RTCP_BLOCKS) return 0;
        size_t bytes = 28 + static_cast<size_t>(rc) * 24;
        if (off + bytes > max_len) return 0;

        write_rtcp_hdr(out_buf + off, rc, static_cast<uint8_t>(RtcpType::SR), static_cast<uint16_t>(bytes / 4 - 1));
        write_be32(out_buf + off + 4, c.sr.sender_ssrc);
        write_be32(out_buf + off + 8, c.sr.ntp_msw);
        write_be32(out_buf + off + 12, c.sr.ntp_lsw);
        write_be32(out_buf + off + 16, c.sr.rtp_timestamp);
        write_be32(out_buf + off + 20, c.sr.packet_count);
        write_be32(out_buf + off + 24, c.sr.octet_count);
        for (uint8_t i = 0; i < rc; i++) {
            write_report_block(out_buf + off + 28 + static_cast<size_t>(i) * 24, c.sr.reports[i]);
        }
        off += bytes;
    }

    if (c.has_rr) {
        uint8_t rc = c.rr.report_count;
        if (rc > MAX_RTCP_BLOCKS) return 0;
        size_t bytes = 8 + static_cast<size_t>(rc) * 24;
        if (off + bytes > max_len) return 0;

        write_rtcp_hdr(out_buf + off, rc, static_cast<uint8_t>(RtcpType::RR), static_cast<uint16_t>(bytes / 4 - 1));
        write_be32(out_buf + off + 4, c.rr.sender_ssrc);
        for (uint8_t i = 0; i < rc; i++) {
            write_report_block(out_buf + off + 8 + static_cast<size_t>(i) * 24, c.rr.reports[i]);
        }
        off += bytes;
    }

    if (c.has_sdes) {
        uint8_t clen = c.sdes.cname_len;
        if (clen > MAX_SDES_TEXT) return 0;
        // SSRC (4) + item_type (1) + len (1) + text (clen) + END (1), padded to 4 bytes
        size_t chunk_raw = 4 + 2 + static_cast<size_t>(clen) + 1;
        size_t chunk_padded = (chunk_raw + 3U) & ~size_t(3U);
        size_t bytes = 4 + chunk_padded;
        if (off + bytes > max_len) return 0;

        write_rtcp_hdr(out_buf + off, 1, static_cast<uint8_t>(RtcpType::SDES), static_cast<uint16_t>(bytes / 4 - 1));
        write_be32(out_buf + off + 4, c.sdes.ssrc);
        out_buf[off + 8] = static_cast<uint8_t>(SdesType::CNAME);
        out_buf[off + 9] = clen;
        if (clen > 0) {
            memcpy(out_buf + off + 10, c.sdes.cname, clen);
        }
        for (size_t p = 10 + clen; p < bytes; p++) {
            out_buf[off + p] = 0;
        }
        off += bytes;
    }

    if (c.has_nack) {
        uint8_t n = c.nack.entry_count;
        if (n == 0 || n > MAX_NACK_ENTRIES) return 0;
        size_t bytes = 12 + static_cast<size_t>(n) * 4;
        if (off + bytes > max_len) return 0;

        write_rtcp_hdr(
            out_buf + off,
            static_cast<uint8_t>(RtpfbFmt::NACK),
            static_cast<uint8_t>(RtcpType::RTPFB),
            static_cast<uint16_t>(bytes / 4 - 1)
        );
        write_be32(out_buf + off + 4, c.nack.sender_ssrc);
        write_be32(out_buf + off + 8, c.nack.media_ssrc);
        for (uint8_t i = 0; i < n; i++) {
            write_be16(out_buf + off + 12 + static_cast<size_t>(i) * 4, c.nack.entries[i].pid);
            write_be16(out_buf + off + 14 + static_cast<size_t>(i) * 4, c.nack.entries[i].blp);
        }
        off += bytes;
    }

    if (c.has_bye) {
        size_t bytes = 8;
        if (off + bytes > max_len) return 0;
        write_rtcp_hdr(out_buf + off, 1, static_cast<uint8_t>(RtcpType::BYE), 1);
        write_be32(out_buf + off + 4, c.bye.ssrc);
        off += bytes;
    }

    return off;
}

bool decode_rtcp_compound(const uint8_t* buf, size_t len, RtcpCompound& out_c) {
    if (!buf || len < 4 || (len & 3U) != 0) return false;
    out_c = RtcpCompound{};

    size_t off = 0;
    while (off < len) {
        if (off + 4 > len) return false;
        uint8_t b0 = buf[off];
        if (((b0 >> 6) & 0x03U) != RTP_VERSION) return false;

        uint8_t rc = static_cast<uint8_t>(b0 & 0x1FU);
        uint8_t pt = buf[off + 1];
        uint16_t words_minus_one = read_be16(buf + off + 2);
        size_t pkt_bytes = (static_cast<size_t>(words_minus_one) + 1U) * 4U;
        if (off + pkt_bytes > len) return false;

        switch (static_cast<RtcpType>(pt)) {
            case RtcpType::SR: {
                if (pkt_bytes < 28 + static_cast<size_t>(rc) * 24 || rc > MAX_RTCP_BLOCKS) return false;
                out_c.has_sr = true;
                out_c.sr.sender_ssrc = read_be32(buf + off + 4);
                out_c.sr.ntp_msw = read_be32(buf + off + 8);
                out_c.sr.ntp_lsw = read_be32(buf + off + 12);
                out_c.sr.rtp_timestamp = read_be32(buf + off + 16);
                out_c.sr.packet_count = read_be32(buf + off + 20);
                out_c.sr.octet_count = read_be32(buf + off + 24);
                out_c.sr.report_count = rc;
                for (uint8_t i = 0; i < rc; i++) {
                    read_report_block(buf + off + 28 + static_cast<size_t>(i) * 24, out_c.sr.reports[i]);
                }
                break;
            }
            case RtcpType::RR: {
                if (pkt_bytes < 8 + static_cast<size_t>(rc) * 24 || rc > MAX_RTCP_BLOCKS) return false;
                out_c.has_rr = true;
                out_c.rr.sender_ssrc = read_be32(buf + off + 4);
                out_c.rr.report_count = rc;
                for (uint8_t i = 0; i < rc; i++) {
                    read_report_block(buf + off + 8 + static_cast<size_t>(i) * 24, out_c.rr.reports[i]);
                }
                break;
            }
            case RtcpType::SDES: {
                if (pkt_bytes < 8) return false;
                if (rc >= 1) {
                    out_c.has_sdes = true;
                    out_c.sdes.ssrc = read_be32(buf + off + 4);
                    size_t p = off + 8;
                    size_t end = off + pkt_bytes;
                    while (p < end) {
                        uint8_t item_type = buf[p];
                        if (item_type == 0) break;
                        if (p + 2 > end) return false;
                        uint8_t ilen = buf[p + 1];
                        if (p + 2 + ilen > end) return false;
                        if (item_type == static_cast<uint8_t>(SdesType::CNAME) && ilen <= MAX_SDES_TEXT) {
                            out_c.sdes.cname_len = ilen;
                            memcpy(out_c.sdes.cname, buf + p + 2, ilen);
                        }
                        p += 2 + ilen;
                    }
                }
                break;
            }
            case RtcpType::RTPFB: {
                if (rc == static_cast<uint8_t>(RtpfbFmt::NACK)) {
                    if (pkt_bytes < 12) return false;
                    size_t n = (pkt_bytes - 12) / 4;
                    if (n > MAX_NACK_ENTRIES) n = MAX_NACK_ENTRIES;
                    out_c.has_nack = true;
                    out_c.nack.sender_ssrc = read_be32(buf + off + 4);
                    out_c.nack.media_ssrc = read_be32(buf + off + 8);
                    out_c.nack.entry_count = static_cast<uint8_t>(n);
                    for (size_t i = 0; i < n; i++) {
                        out_c.nack.entries[i].pid = read_be16(buf + off + 12 + i * 4);
                        out_c.nack.entries[i].blp = read_be16(buf + off + 14 + i * 4);
                    }
                }
                break;
            }
            case RtcpType::BYE: {
                if (pkt_bytes >= 8 && rc >= 1) {
                    out_c.has_bye = true;
                    out_c.bye.ssrc = read_be32(buf + off + 4);
                }
                break;
            }
            default:
                break;
        }
        off += pkt_bytes;
    }

    return out_c.has_sr || out_c.has_rr || out_c.has_sdes || out_c.has_nack || out_c.has_bye;
}

uint8_t build_nack_entries(const uint16_t* missing_seqs, size_t count, RtcpNackEntry* out_entries, size_t max_entries) {
    if (!missing_seqs || count == 0 || !out_entries || max_entries == 0) return 0;

    // Sort a local copy using modular seq_lt
    uint16_t sorted[128];
    size_t n = count > 128 ? 128 : count;
    for (size_t i = 0; i < n; i++) sorted[i] = missing_seqs[i];
    for (size_t i = 1; i < n; i++) {
        uint16_t key = sorted[i];
        size_t j = i;
        while (j > 0 && seq_lt(key, sorted[j - 1])) {
            sorted[j] = sorted[j - 1];
            j--;
        }
        sorted[j] = key;
    }

    uint8_t out_n = 0;
    size_t idx = 0;
    while (idx < n && out_n < max_entries) {
        uint16_t pid = sorted[idx++];
        uint16_t blp = 0;
        while (idx < n) {
            int32_t d = seq_diff(sorted[idx], pid);
            if (d == 0) {
                idx++;
                continue;
            }
            if (d >= 1 && d <= 16) {
                blp |= static_cast<uint16_t>(1U << (d - 1));
                idx++;
            } else {
                break;
            }
        }
        out_entries[out_n++] = RtcpNackEntry{pid, blp};
    }
    return out_n;
}

size_t expand_nack_entries(const RtcpNackPacket& nack, uint16_t* out_seqs, size_t max_seqs) {
    if (!out_seqs || max_seqs == 0) return 0;
    size_t count = 0;
    for (uint8_t i = 0; i < nack.entry_count; i++) {
        if (count >= max_seqs) break;
        uint16_t pid = nack.entries[i].pid;
        uint16_t blp = nack.entries[i].blp;
        out_seqs[count++] = pid;
        for (int b = 0; b < 16; b++) {
            if ((blp & static_cast<uint16_t>(1U << b)) != 0) {
                if (count >= max_seqs) break;
                out_seqs[count++] = static_cast<uint16_t>(pid + static_cast<uint16_t>(b + 1));
            }
        }
    }
    return count;
}

uint32_t compute_rtcp_rtt_compact(uint32_t arrival_compact_ntp, const RtcpReportBlock& rb) {
    if (rb.lsr == 0) return 0;
    uint32_t sum = rb.lsr + rb.dlsr;
    if (arrival_compact_ntp < sum) return 0;
    return arrival_compact_ntp - sum;
}

} // namespace rtp
