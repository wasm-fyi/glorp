#include "tcp_wire.hpp"
#include <string.h>

namespace tcp {

uint16_t compute_tcp_checksum(uint32_t src_ip, uint32_t dst_ip, const uint8_t* tcp_bytes, size_t tcp_len) {
    uint32_t sum = 0;

    // IPv4 pseudo-header: src_ip (4) + dst_ip (4) + zero (1) + proto=6 (1) + tcp_len (2)
    sum += (src_ip >> 16) & 0xFFFFU;
    sum += src_ip & 0xFFFFU;
    sum += (dst_ip >> 16) & 0xFFFFU;
    sum += dst_ip & 0xFFFFU;
    sum += 6U;
    sum += static_cast<uint32_t>(tcp_len);

    size_t i = 0;
    while (i + 1 < tcp_len) {
        sum += read_be16(tcp_bytes + i);
        i += 2;
    }
    if (i < tcp_len) {
        sum += static_cast<uint32_t>(tcp_bytes[i]) << 8;
    }

    while (sum >> 16) {
        sum = (sum & 0xFFFFU) + (sum >> 16);
    }
    return static_cast<uint16_t>(~sum & 0xFFFFU);
}

size_t encode_tcp_segment(
    const TcpSegment& seg,
    uint32_t src_ip,
    uint32_t dst_ip,
    uint8_t* out_buf,
    size_t max_len
) {
    if (!out_buf || seg.payload_len > MAX_SEG_PAYLOAD || max_len < 20) return 0;

    uint8_t opt_buf[40]{};
    size_t opt_len = 0;

    if (seg.opts.has_mss) {
        if (opt_len + 4 > sizeof(opt_buf)) return 0;
        opt_buf[opt_len++] = OPT_MSS;
        opt_buf[opt_len++] = 4;
        write_be16(opt_buf + opt_len, seg.opts.mss);
        opt_len += 2;
    }
    if (seg.opts.has_wscale) {
        if (opt_len + 3 > sizeof(opt_buf)) return 0;
        opt_buf[opt_len++] = OPT_WSCALE;
        opt_buf[opt_len++] = 3;
        opt_buf[opt_len++] = seg.opts.wscale;
    }
    if (seg.opts.sack_permitted) {
        if (opt_len + 2 > sizeof(opt_buf)) return 0;
        opt_buf[opt_len++] = OPT_SACK_PERM;
        opt_buf[opt_len++] = 2;
    }
    if (seg.opts.has_ts) {
        if (opt_len + 10 > sizeof(opt_buf)) return 0;
        opt_buf[opt_len++] = OPT_TIMESTAMP;
        opt_buf[opt_len++] = 10;
        write_be32(opt_buf + opt_len, seg.opts.ts_val);
        write_be32(opt_buf + opt_len + 4, seg.opts.ts_ecr);
        opt_len += 8;
    }
    if (seg.opts.sack_count > 0) {
        uint8_t sc = seg.opts.sack_count;
        if (sc > MAX_SACK_BLOCKS) sc = MAX_SACK_BLOCKS;
        size_t need = 2 + static_cast<size_t>(sc) * 8;
        if (opt_len + need <= sizeof(opt_buf)) {
            opt_buf[opt_len++] = OPT_SACK;
            opt_buf[opt_len++] = static_cast<uint8_t>(need);
            for (uint8_t i = 0; i < sc; i++) {
                write_be32(opt_buf + opt_len, seg.opts.sacks[i].left);
                write_be32(opt_buf + opt_len + 4, seg.opts.sacks[i].right);
                opt_len += 8;
            }
        }
    }

    while ((opt_len & 3U) != 0) {
        opt_buf[opt_len++] = OPT_NOP;
    }

    size_t hdr_len = 20 + opt_len;
    size_t total_len = hdr_len + seg.payload_len;
    if (total_len > max_len) return 0;

    write_be16(out_buf + 0, seg.src_port);
    write_be16(out_buf + 2, seg.dst_port);
    write_be32(out_buf + 4, seg.seq);
    write_be32(out_buf + 8, seg.ack);
    out_buf[12] = static_cast<uint8_t>((hdr_len / 4U) << 4);
    out_buf[13] = static_cast<uint8_t>(seg.flags & 0x3FU);
    write_be16(out_buf + 14, seg.window);
    write_be16(out_buf + 16, 0); // Checksum placeholder
    write_be16(out_buf + 18, seg.urgent_ptr);

    if (opt_len > 0) {
        memcpy(out_buf + 20, opt_buf, opt_len);
    }
    if (seg.payload_len > 0) {
        memcpy(out_buf + hdr_len, seg.payload, seg.payload_len);
    }

    uint16_t csum = compute_tcp_checksum(src_ip, dst_ip, out_buf, total_len);
    write_be16(out_buf + 16, csum);
    return total_len;
}

bool decode_tcp_segment(
    const uint8_t* buf,
    size_t len,
    uint32_t src_ip,
    uint32_t dst_ip,
    TcpSegment& out_seg,
    bool verify_checksum
) {
    if (!buf || len < 20) return false;

    uint8_t data_off_words = static_cast<uint8_t>(buf[12] >> 4);
    size_t hdr_len = static_cast<size_t>(data_off_words) * 4U;
    if (hdr_len < 20 || hdr_len > len) return false;

    if (verify_checksum) {
        if (compute_tcp_checksum(src_ip, dst_ip, buf, len) != 0) {
            return false;
        }
    }

    out_seg = TcpSegment{};
    out_seg.src_port = read_be16(buf + 0);
    out_seg.dst_port = read_be16(buf + 2);
    out_seg.seq = read_be32(buf + 4);
    out_seg.ack = read_be32(buf + 8);
    out_seg.flags = static_cast<uint8_t>(buf[13] & 0x3FU);
    out_seg.window = read_be16(buf + 14);
    out_seg.urgent_ptr = read_be16(buf + 18);

    // Parse TCP options
    size_t p = 20;
    while (p < hdr_len) {
        uint8_t kind = buf[p];
        if (kind == OPT_EOL) break;
        if (kind == OPT_NOP) {
            p++;
            continue;
        }
        if (p + 1 >= hdr_len) return false;
        uint8_t olen = buf[p + 1];
        if (olen < 2 || p + olen > hdr_len) return false;

        switch (kind) {
            case OPT_MSS:
                if (olen == 4) {
                    out_seg.opts.has_mss = true;
                    out_seg.opts.mss = read_be16(buf + p + 2);
                }
                break;
            case OPT_WSCALE:
                if (olen == 3) {
                    out_seg.opts.has_wscale = true;
                    out_seg.opts.wscale = buf[p + 2];
                }
                break;
            case OPT_SACK_PERM:
                if (olen == 2) {
                    out_seg.opts.sack_permitted = true;
                }
                break;
            case OPT_TIMESTAMP:
                if (olen == 10) {
                    out_seg.opts.has_ts = true;
                    out_seg.opts.ts_val = read_be32(buf + p + 2);
                    out_seg.opts.ts_ecr = read_be32(buf + p + 6);
                }
                break;
            case OPT_SACK: {
                size_t nb = (olen - 2) / 8;
                for (size_t i = 0; i < nb && out_seg.opts.sack_count < MAX_SACK_BLOCKS; i++) {
                    SackBlock blk;
                    blk.left = read_be32(buf + p + 2 + i * 8);
                    blk.right = read_be32(buf + p + 6 + i * 8);
                    out_seg.opts.sacks[out_seg.opts.sack_count++] = blk;
                }
                break;
            }
            default:
                break;
        }
        p += olen;
    }

    size_t plen = len - hdr_len;
    if (plen > MAX_SEG_PAYLOAD) return false;
    out_seg.payload_len = static_cast<uint16_t>(plen);
    if (plen > 0) {
        memcpy(out_seg.payload, buf + hdr_len, plen);
    }
    return true;
}

} // namespace tcp
