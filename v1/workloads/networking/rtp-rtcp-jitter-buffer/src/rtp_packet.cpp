#include "rtp_packet.hpp"
#include "xxhash.h"
#include <string.h>

namespace rtp {

uint64_t RtpPacket::payload_hash() const {
    return XXH64(payload, payload_len, static_cast<uint64_t>(seq) ^ (static_cast<uint64_t>(timestamp) << 16));
}

size_t encode_rtp_packet(const RtpPacket& pkt, uint8_t* out_buf, size_t max_len) {
    if (!out_buf || pkt.version != RTP_VERSION) return 0;
    if (pkt.csrc_count > MAX_CSRC_COUNT) return 0;
    if (pkt.extension && pkt.ext_word_count > MAX_EXT_WORDS) return 0;
    if (pkt.payload_len > MAX_PAYLOAD_BYTES) return 0;
    if (pkt.padding && pkt.padding_len == 0) return 0;

    size_t header_len = 12 + static_cast<size_t>(pkt.csrc_count) * 4;
    if (pkt.extension) {
        header_len += 4 + static_cast<size_t>(pkt.ext_word_count) * 4;
    }
    size_t pad = pkt.padding ? static_cast<size_t>(pkt.padding_len) : 0;
    size_t total = header_len + static_cast<size_t>(pkt.payload_len) + pad;
    if (total > max_len) return 0;

    uint8_t b0 = static_cast<uint8_t>((pkt.version & 0x03U) << 6);
    if (pkt.padding) b0 |= 0x20U;
    if (pkt.extension) b0 |= 0x10U;
    b0 |= static_cast<uint8_t>(pkt.csrc_count & 0x0FU);

    uint8_t b1 = static_cast<uint8_t>(pkt.payload_type & 0x7FU);
    if (pkt.marker) b1 |= 0x80U;

    out_buf[0] = b0;
    out_buf[1] = b1;
    write_be16(out_buf + 2, pkt.seq);
    write_be32(out_buf + 4, pkt.timestamp);
    write_be32(out_buf + 8, pkt.ssrc);

    size_t off = 12;
    for (uint8_t i = 0; i < pkt.csrc_count; i++) {
        write_be32(out_buf + off, pkt.csrc[i]);
        off += 4;
    }

    if (pkt.extension) {
        write_be16(out_buf + off, pkt.ext_profile);
        write_be16(out_buf + off + 2, pkt.ext_word_count);
        off += 4;
        for (uint16_t i = 0; i < pkt.ext_word_count; i++) {
            write_be32(out_buf + off, pkt.ext_words[i]);
            off += 4;
        }
    }

    if (pkt.payload_len > 0) {
        memcpy(out_buf + off, pkt.payload, pkt.payload_len);
        off += pkt.payload_len;
    }

    if (pkt.padding) {
        for (size_t i = 0; i + 1 < pad; i++) {
            out_buf[off + i] = 0;
        }
        out_buf[off + pad - 1] = pkt.padding_len;
        off += pad;
    }

    return off;
}

bool decode_rtp_packet(const uint8_t* buf, size_t len, RtpPacket& out_pkt) {
    if (!buf || len < 12) return false;

    uint8_t b0 = buf[0];
    uint8_t version = static_cast<uint8_t>((b0 >> 6) & 0x03U);
    if (version != RTP_VERSION) return false;

    bool padding = (b0 & 0x20U) != 0;
    bool extension = (b0 & 0x10U) != 0;
    uint8_t cc = static_cast<uint8_t>(b0 & 0x0FU);

    uint8_t b1 = buf[1];
    bool marker = (b1 & 0x80U) != 0;
    uint8_t pt = static_cast<uint8_t>(b1 & 0x7FU);

    size_t off = 12 + static_cast<size_t>(cc) * 4;
    if (off > len) return false;

    out_pkt = RtpPacket{};
    out_pkt.version = version;
    out_pkt.padding = padding;
    out_pkt.extension = extension;
    out_pkt.marker = marker;
    out_pkt.payload_type = pt;
    out_pkt.seq = read_be16(buf + 2);
    out_pkt.timestamp = read_be32(buf + 4);
    out_pkt.ssrc = read_be32(buf + 8);
    out_pkt.csrc_count = cc;

    for (uint8_t i = 0; i < cc; i++) {
        out_pkt.csrc[i] = read_be32(buf + 12 + static_cast<size_t>(i) * 4);
    }

    if (extension) {
        if (off + 4 > len) return false;
        out_pkt.ext_profile = read_be16(buf + off);
        out_pkt.ext_word_count = read_be16(buf + off + 2);
        off += 4;
        size_t ext_bytes = static_cast<size_t>(out_pkt.ext_word_count) * 4;
        if (off + ext_bytes > len || out_pkt.ext_word_count > MAX_EXT_WORDS) {
            return false;
        }
        for (uint16_t i = 0; i < out_pkt.ext_word_count; i++) {
            out_pkt.ext_words[i] = read_be32(buf + off + static_cast<size_t>(i) * 4);
        }
        off += ext_bytes;
    }

    size_t payload_end = len;
    if (padding) {
        if (off >= len) return false;
        uint8_t pad_len = buf[len - 1];
        if (pad_len == 0 || off + static_cast<size_t>(pad_len) > len) {
            return false;
        }
        out_pkt.padding_len = pad_len;
        payload_end = len - static_cast<size_t>(pad_len);
    }

    size_t plen = payload_end - off;
    if (plen > MAX_PAYLOAD_BYTES) return false;
    out_pkt.payload_len = static_cast<uint16_t>(plen);
    if (plen > 0) {
        memcpy(out_pkt.payload, buf + off, plen);
    }
    return true;
}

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
) {
    if (!frame_data || frame_len == 0 || max_payload_per_pkt == 0 || !out_pkts || max_pkts == 0) {
        return 0;
    }
    if (max_payload_per_pkt > MAX_PAYLOAD_BYTES) {
        max_payload_per_pkt = MAX_PAYLOAD_BYTES;
    }

    size_t num_pkts = (frame_len + max_payload_per_pkt - 1) / max_payload_per_pkt;
    if (num_pkts > max_pkts) return 0;

    size_t offset = 0;
    for (size_t i = 0; i < num_pkts; i++) {
        size_t chunk = frame_len - offset;
        if (chunk > max_payload_per_pkt) chunk = max_payload_per_pkt;

        RtpPacket& p = out_pkts[i];
        p = RtpPacket{};
        p.version = RTP_VERSION;
        p.payload_type = payload_type & 0x7FU;
        p.marker = (i + 1 == num_pkts);
        p.seq = inout_seq++;
        p.timestamp = rtp_timestamp;
        p.ssrc = ssrc;
        p.payload_len = static_cast<uint16_t>(chunk);
        memcpy(p.payload, frame_data + offset, chunk);

        offset += chunk;
    }
    return num_pkts;
}

} // namespace rtp
