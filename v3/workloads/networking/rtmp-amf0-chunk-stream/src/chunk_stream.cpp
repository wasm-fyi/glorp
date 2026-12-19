#include "rtmp.hpp"

namespace rtmp {

static inline uint32_t read_be24(const uint8_t *p) {
    return (uint32_t(p[0]) << 16) | (uint32_t(p[1]) << 8) | uint32_t(p[2]);
}

static inline uint32_t read_be32(const uint8_t *p) {
    return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) |
           (uint32_t(p[2]) << 8) | uint32_t(p[3]);
}

static inline uint32_t read_le32(const uint8_t *p) {
    return uint32_t(p[0]) | (uint32_t(p[1]) << 8) |
           (uint32_t(p[2]) << 16) | (uint32_t(p[3]) << 24);
}

void session_init(RtmpSession *sess) {
    memset(sess, 0, sizeof(*sess));
    sess->chunk_size = 128;
    sess->peer_chunk_size = 128;
    sess->window_ack_size = 2500000;
    sess->peer_bw = 2500000;
    sess->peer_bw_limit = 2;
    sess->digest = 0x9E3779B97F4A7C15ULL;
}

static ChunkStreamSlot *get_or_alloc_slot(RtmpSession *sess, uint32_t csid, uint32_t pos) {
    int32_t free_idx = -1;
    for (uint32_t i = 0; i < MAX_CSIDS; i++) {
        if (sess->slots[i].active) {
            if (sess->slots[i].csid == csid) {
                return &sess->slots[i];
            }
        } else if (free_idx < 0) {
            free_idx = int32_t(i);
        }
    }
    if (free_idx < 0) {
        rtmp_throw_proto_err(int32_t(ProtoErr::BadCsid), int32_t(pos));
    }
    ChunkStreamSlot *slot = &sess->slots[free_idx];
    slot->active = true;
    slot->csid = csid;
    slot->buf = (uint8_t *)glorp_malloc(MAX_MSG_BYTES);
    return slot;
}

static void handle_protocol_control(RtmpSession *sess, const ChunkStreamSlot *slot) {
    const uint8_t *p = slot->buf;
    uint32_t n = slot->msg_len;
    switch (MsgType(slot->msg_type_id)) {
        case MsgType::SetChunkSize: {
            if (n < 4) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), 0);
            uint32_t sz = read_be32(p);
            if (sz == 0 || (sz & 0x80000000u) != 0) {
                rtmp_throw_proto_err(int32_t(ProtoErr::BadChunkSize), int32_t(sz));
            }
            sess->peer_chunk_size = sz;
            break;
        }
        case MsgType::AbortMessage: {
            if (n < 4) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), 0);
            uint32_t abort_csid = read_be32(p);
            for (uint32_t i = 0; i < MAX_CSIDS; i++) {
                if (sess->slots[i].active && sess->slots[i].csid == abort_csid) {
                    sess->slots[i].bytes_read = 0;
                    break;
                }
            }
            break;
        }
        case MsgType::Acknowledgement: {
            if (n < 4) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), 0);
            sess->last_ack_sent = read_be32(p);
            break;
        }
        case MsgType::UserControl: {
            if (n >= 6) {
                uint16_t ev = uint16_t((uint16_t(p[0]) << 8) | p[1]);
                uint32_t arg = read_be32(p + 2);
                sess->digest = glorp_fnv1a64_u64(sess->digest, (uint64_t(ev) << 32) | arg);
            }
            break;
        }
        case MsgType::WindowAckSize: {
            if (n < 4) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), 0);
            sess->window_ack_size = read_be32(p);
            break;
        }
        case MsgType::SetPeerBandwidth: {
            if (n < 5) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), 0);
            sess->peer_bw = read_be32(p);
            sess->peer_bw_limit = p[4];
            break;
        }
        default:
            break;
    }
}

[[gnu::noinline]] static int32_t step_chunk_fsm(RtmpSession *sess, ChunkStreamSlot *slot,
                                              const uint8_t *data, uint32_t len, uint32_t pos);

[[gnu::noinline]] static int32_t step_dispatch_msg(RtmpSession *sess, ChunkStreamSlot *slot,
                                                 const uint8_t *data, uint32_t len, uint32_t pos) {
    sess->msgs_completed++;
    uint64_t hdr_tag = (uint64_t(slot->csid) << 40) | (uint64_t(slot->msg_type_id) << 32) |
                       uint64_t(slot->timestamp);
    sess->digest = glorp_fnv1a64_u64(sess->digest, hdr_tag);

    if (slot->csid == 2 && slot->msg_stream_id == 0 && slot->msg_type_id <= 6) {
        handle_protocol_control(sess, slot);
    } else if (slot->msg_type_id == uint8_t(MsgType::CommandAmf0) ||
               slot->msg_type_id == uint8_t(MsgType::DataAmf0)) {
        decode_amf0_command(sess, slot->msg_type_id, slot->buf, slot->msg_len);
    } else {
        sess->av_bytes_processed += slot->msg_len;
        sess->digest = XXH64(slot->buf, slot->msg_len, sess->digest);
    }
    slot->bytes_read = 0;

    if (pos >= len) {
        return int32_t(pos);
    }
    [[clang::musttail]] return step_chunk_fsm(sess, nullptr, data, len, pos);
}

[[gnu::noinline]] static int32_t step_chunk_fsm(RtmpSession *sess, ChunkStreamSlot *slot,
                                              const uint8_t *data, uint32_t len, uint32_t pos) {
    (void)slot;
    if (pos >= len) {
        return int32_t(pos);
    }
    uint8_t bh0 = data[pos++];
    uint8_t fmt = (bh0 >> 6) & 0x03;
    uint32_t csid = bh0 & 0x3F;
    if (csid == 0) {
        if (pos >= len) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), int32_t(pos));
        csid = 64u + uint32_t(data[pos++]);
    } else if (csid == 1) {
        if (pos + 2 > len) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), int32_t(pos));
        csid = 64u + uint32_t(data[pos]) + (uint32_t(data[pos + 1]) << 8);
        pos += 2;
    }
    if (csid < 2) {
        rtmp_throw_proto_err(int32_t(ProtoErr::BadCsid), int32_t(pos));
    }

    slot = get_or_alloc_slot(sess, csid, pos);
    uint32_t raw_ts = 0;
    bool ext_ts_present = false;

    if (fmt == 0) {
        if (pos + 11 > len) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), int32_t(pos));
        raw_ts = read_be24(data + pos);
        slot->msg_len = read_be24(data + pos + 3);
        slot->msg_type_id = data[pos + 6];
        slot->msg_stream_id = read_le32(data + pos + 7);
        pos += 11;
        ext_ts_present = (raw_ts == 0xFFFFFFu);
        slot->has_ext_ts = ext_ts_present;
        if (!ext_ts_present) slot->timestamp = raw_ts;
        slot->timestamp_delta = 0;
    } else if (fmt == 1) {
        if (pos + 7 > len) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), int32_t(pos));
        raw_ts = read_be24(data + pos);
        slot->msg_len = read_be24(data + pos + 3);
        slot->msg_type_id = data[pos + 6];
        pos += 7;
        ext_ts_present = (raw_ts == 0xFFFFFFu);
        slot->has_ext_ts = ext_ts_present;
        if (!ext_ts_present) {
            slot->timestamp_delta = raw_ts;
            slot->timestamp += raw_ts;
        }
    } else if (fmt == 2) {
        if (pos + 3 > len) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), int32_t(pos));
        raw_ts = read_be24(data + pos);
        pos += 3;
        ext_ts_present = (raw_ts == 0xFFFFFFu);
        slot->has_ext_ts = ext_ts_present;
        if (!ext_ts_present) {
            slot->timestamp_delta = raw_ts;
            slot->timestamp += raw_ts;
        }
    } else {
        // fmt == 3: inherit previous header; if previous header had ext_ts, read 4-byte ext_ts
        ext_ts_present = slot->has_ext_ts;
        if (slot->bytes_read == 0 && !ext_ts_present) {
            slot->timestamp += slot->timestamp_delta;
        }
    }

    if (ext_ts_present) {
        if (pos + 4 > len) rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), int32_t(pos));
        uint32_t ext_ts = read_be32(data + pos);
        pos += 4;
        if (fmt == 0) {
            slot->timestamp = ext_ts;
        } else if (fmt == 1 || fmt == 2) {
            slot->timestamp_delta = ext_ts;
            slot->timestamp += ext_ts;
        } else if (slot->bytes_read == 0) {
            slot->timestamp = ext_ts;
        }
    }

    if (slot->msg_len > MAX_MSG_BYTES) {
        rtmp_throw_proto_err(int32_t(ProtoErr::MsgTooLarge), int32_t(pos));
    }

    uint32_t rem = slot->msg_len - slot->bytes_read;
    uint32_t take = rem < sess->peer_chunk_size ? rem : sess->peer_chunk_size;
    if (pos + take > len) {
        rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedHeader), int32_t(pos));
    }
    if (take > 0) {
        // Uses Wasm bulk-memory memory.copy
        memcpy(slot->buf + slot->bytes_read, data + pos, take);
        slot->bytes_read += take;
        pos += take;
    }

    sess->chunks_parsed++;
    sess->bytes_received += take;

    if (slot->bytes_read == slot->msg_len) {
        [[clang::musttail]] return step_dispatch_msg(sess, slot, data, len, pos);
    }
    if (pos >= len) {
        return int32_t(pos);
    }
    [[clang::musttail]] return step_chunk_fsm(sess, nullptr, data, len, pos);
}

int32_t parse_rtmp_stream(RtmpSession *sess, const uint8_t *data, uint32_t len) {
    return step_chunk_fsm(sess, nullptr, data, len, 0);
}

} // namespace rtmp

extern "C" int32_t rtmp_parse_record_inner(void *sess, const uint8_t *buf, uint32_t len) {
    return rtmp::parse_rtmp_stream((rtmp::RtmpSession *)sess, buf, len);
}
