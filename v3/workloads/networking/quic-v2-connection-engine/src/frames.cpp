#include "quic.hpp"

namespace quicv2 {

// ============================================================================
// RFC 9000 Section 16 Variable-Length Integer Codec
// ============================================================================
size_t varint_encode(uint8_t *dst, uint64_t val) {
    if (val < 64ULL) {
        dst[0] = static_cast<uint8_t>(val);
        return 1;
    } else if (val < 16384ULL) {
        dst[0] = static_cast<uint8_t>(0x40u | ((val >> 8) & 0x3fu));
        dst[1] = static_cast<uint8_t>(val & 0xffu);
        return 2;
    } else if (val < 1073741824ULL) {
        dst[0] = static_cast<uint8_t>(0x80u | ((val >> 24) & 0x3fu));
        dst[1] = static_cast<uint8_t>((val >> 16) & 0xffu);
        dst[2] = static_cast<uint8_t>((val >> 8) & 0xffu);
        dst[3] = static_cast<uint8_t>(val & 0xffu);
        return 4;
    } else {
        val &= 0x3fffffffffffffffULL;
        dst[0] = static_cast<uint8_t>(0xc0u | ((val >> 56) & 0x3fu));
        for (int i = 1; i < 8; ++i) {
            dst[i] = static_cast<uint8_t>((val >> ((7 - i) * 8)) & 0xffu);
        }
        return 8;
    }
}

size_t varint_decode(const uint8_t *src, size_t avail, uint64_t *out) {
    if (avail == 0) return 0;
    uint8_t first = src[0];
    size_t len = 1u << (first >> 6);
    if (avail < len) return 0;
    uint64_t v = static_cast<uint64_t>(first & 0x3fu);
    for (size_t i = 1; i < len; ++i) {
        v = (v << 8) | src[i];
    }
    *out = v;
    return len;
}

// ============================================================================
// QUIC v2 Frame Builders
// ============================================================================
size_t build_crypto_frame(uint8_t *dst, uint64_t off, const uint8_t *data, size_t len) {
    size_t pos = 0;
    dst[pos++] = 0x06; // CRYPTO
    pos += varint_encode(dst + pos, off);
    pos += varint_encode(dst + pos, len);
    memcpy(dst + pos, data, len);
    return pos + len;
}

size_t build_stream_frame(uint8_t *dst, uint64_t sid, uint64_t off,
                          const uint8_t *data, size_t len, bool fin) {
    size_t pos = 0;
    uint8_t ftype = 0x08u | 0x02u; // LEN bit always set
    if (off > 0) ftype |= 0x04u;   // OFF bit
    if (fin) ftype |= 0x01u;       // FIN bit
    dst[pos++] = ftype;
    pos += varint_encode(dst + pos, sid);
    if (off > 0) pos += varint_encode(dst + pos, off);
    pos += varint_encode(dst + pos, len);
    memcpy(dst + pos, data, len);
    return pos + len;
}

size_t build_ack_frame(uint8_t *dst, uint64_t largest_acked, uint64_t ack_delay, uint64_t first_range) {
    size_t pos = 0;
    dst[pos++] = 0x02; // ACK
    pos += varint_encode(dst + pos, largest_acked);
    pos += varint_encode(dst + pos, ack_delay);
    pos += varint_encode(dst + pos, 0); // ACK range count = 0
    pos += varint_encode(dst + pos, first_range);
    return pos;
}

size_t build_new_cid_frame(uint8_t *dst, uint64_t seq, uint64_t retire_prior,
                           const ConnId &cid, const uint8_t token[16]) {
    size_t pos = 0;
    dst[pos++] = 0x18; // NEW_CONNECTION_ID
    pos += varint_encode(dst + pos, seq);
    pos += varint_encode(dst + pos, retire_prior);
    dst[pos++] = static_cast<uint8_t>(CID_LEN);
    memcpy(dst + pos, cid.bytes, CID_LEN);
    pos += CID_LEN;
    memcpy(dst + pos, token, 16);
    return pos + 16;
}

size_t build_retire_cid_frame(uint8_t *dst, uint64_t seq) {
    size_t pos = 0;
    dst[pos++] = 0x19; // RETIRE_CONNECTION_ID
    pos += varint_encode(dst + pos, seq);
    return pos;
}

size_t build_path_challenge_frame(uint8_t *dst, const uint8_t data[8]) {
    dst[0] = 0x1a;
    memcpy(dst + 1, data, 8);
    return 9;
}

size_t build_path_response_frame(uint8_t *dst, const uint8_t data[8]) {
    dst[0] = 0x1b;
    memcpy(dst + 1, data, 8);
    return 9;
}

size_t build_handshake_done_frame(uint8_t *dst) {
    dst[0] = 0x1e;
    return 1;
}

size_t build_conn_close_frame(uint8_t *dst, uint64_t err_code) {
    size_t pos = 0;
    dst[pos++] = 0x1c;
    pos += varint_encode(dst + pos, err_code);
    pos += varint_encode(dst + pos, 0); // frame type
    pos += varint_encode(dst + pos, 0); // reason phrase len
    return pos;
}

// ============================================================================
// Wasm 3.0 Tail-Call (`[[clang::musttail]]`) QUIC Frame Decoder State Machine
// Every frame handler tail-calls `dispatch_frame` with zero stack growth!
// ============================================================================
struct FrameCtx {
    QuicConn *conn;
    KeySpace space;
    uint8_t cur_ftype;
    uint32_t decoded_count;
};

__attribute__((noinline))
static int32_t dispatch_frame(FrameCtx *ctx, const uint8_t *p, const uint8_t *end);

static StreamBuf *find_or_open_stream(QuicConn &conn, uint64_t sid) {
    for (size_t i = 0; i < MAX_STREAMS_PER_CONN; ++i) {
        if (conn.streams[i].active && conn.streams[i].stream_id == sid) {
            return &conn.streams[i];
        }
    }
    for (size_t i = 0; i < MAX_STREAMS_PER_CONN; ++i) {
        if (!conn.streams[i].active) {
            conn.streams[i].active = true;
            conn.streams[i].stream_id = sid;
            conn.streams[i].rx_offset = 0;
            conn.streams[i].tx_offset = 0;
            conn.streams[i].max_data = 65536;
            conn.streams[i].payload_digest = glorp_fnv1a64_init();
            conn.streams[i].total_rx_bytes = 0;
            conn.streams[i].fin_received = false;
            return &conn.streams[i];
        }
    }
    return &conn.streams[sid % MAX_STREAMS_PER_CONN];
}

__attribute__((noinline))
static int32_t handle_padding(FrameCtx *ctx, const uint8_t *p, const uint8_t *end) {
    while (p < end && *p == 0x00) ++p;
    ctx->decoded_count++;
    [[clang::musttail]] return dispatch_frame(ctx, p, end);
}

__attribute__((noinline))
static int32_t handle_ack(FrameCtx *ctx, const uint8_t *p, const uint8_t *end) {
    uint64_t largest = 0, delay = 0, range_cnt = 0, first_range = 0;
    size_t c = varint_decode(p, static_cast<size_t>(end - p), &largest);
    if (!c) return -1;
    p += c;
    c = varint_decode(p, static_cast<size_t>(end - p), &delay);
    if (!c) return -1;
    p += c;
    c = varint_decode(p, static_cast<size_t>(end - p), &range_cnt);
    if (!c) return -1;
    p += c;
    c = varint_decode(p, static_cast<size_t>(end - p), &first_range);
    if (!c) return -1;
    p += c;
    for (uint64_t r = 0; r < range_cnt; ++r) {
        uint64_t gap = 0, rlen = 0;
        c = varint_decode(p, static_cast<size_t>(end - p), &gap);
        if (!c) return -1;
        p += c;
        c = varint_decode(p, static_cast<size_t>(end - p), &rlen);
        if (!c) return -1;
        p += c;
    }
    PnSpace &sp = ctx->conn->spaces[static_cast<size_t>(ctx->space)];
    if (largest > sp.largest_acked) sp.largest_acked = largest;
    float sample_rtt = 12.5f + static_cast<float>((delay & 0x3fu) + (first_range & 0x07u)) * 0.5f;
    simd_update_rtt_cwnd(ctx->conn->active_path, sample_rtt, 1200u, false);
    ctx->conn->state_digest = glorp_fnv1a64_u64(ctx->conn->state_digest, largest ^ (delay << 16));
    ctx->decoded_count++;
    [[clang::musttail]] return dispatch_frame(ctx, p, end);
}

__attribute__((noinline))
static int32_t handle_crypto(FrameCtx *ctx, const uint8_t *p, const uint8_t *end) {
    uint64_t off = 0, flen = 0;
    size_t c = varint_decode(p, static_cast<size_t>(end - p), &off);
    if (!c) return -1;
    p += c;
    c = varint_decode(p, static_cast<size_t>(end - p), &flen);
    if (!c || static_cast<size_t>(end - p) < flen) return -1;
    // Update TLS 1.3 handshake transcript digest
    uint8_t msg[64];
    memcpy(msg, ctx->conn->transcript_hash, 32);
    size_t mix_len = flen < 32 ? static_cast<size_t>(flen) : 32;
    memcpy(msg + 32, p, mix_len);
    crypto_blake2b(ctx->conn->transcript_hash, 32, msg, 32 + mix_len);
    ctx->conn->state_digest = glorp_fnv1a64_bytes(ctx->conn->state_digest, p, static_cast<size_t>(flen));
    p += flen;
    ctx->decoded_count++;
    [[clang::musttail]] return dispatch_frame(ctx, p, end);
}

__attribute__((noinline))
static int32_t handle_stream(FrameCtx *ctx, const uint8_t *p, const uint8_t *end) {
    uint8_t ftype = ctx->cur_ftype;
    uint64_t sid = 0, off = 0, flen = 0;
    size_t c = varint_decode(p, static_cast<size_t>(end - p), &sid);
    if (!c) return -1;
    p += c;
    if (ftype & 0x04u) {
        c = varint_decode(p, static_cast<size_t>(end - p), &off);
        if (!c) return -1;
        p += c;
    }
    if (ftype & 0x02u) {
        c = varint_decode(p, static_cast<size_t>(end - p), &flen);
        if (!c || static_cast<size_t>(end - p) < flen) return -1;
        p += c;
    } else {
        flen = static_cast<uint64_t>(end - p);
    }
    StreamBuf *st = find_or_open_stream(*ctx->conn, sid);
    st->rx_offset = off + flen;
    st->total_rx_bytes += static_cast<uint32_t>(flen);
    st->payload_digest = glorp_fnv1a64_bytes(st->payload_digest, p, static_cast<size_t>(flen));
    if (ftype & 0x01u) st->fin_received = true;
    ctx->conn->conn_data_rx += flen;
    ctx->conn->state_digest = glorp_fnv1a64_u64(ctx->conn->state_digest, sid ^ st->payload_digest);
    p += flen;
    ctx->decoded_count++;
    [[clang::musttail]] return dispatch_frame(ctx, p, end);
}

__attribute__((noinline))
static int32_t handle_new_cid(FrameCtx *ctx, const uint8_t *p, const uint8_t *end) {
    uint64_t seq = 0, retire = 0;
    size_t c = varint_decode(p, static_cast<size_t>(end - p), &seq);
    if (!c) return -1;
    p += c;
    c = varint_decode(p, static_cast<size_t>(end - p), &retire);
    if (!c || p >= end) return -1;
    p += c;
    uint8_t clen = *p++;
    if (clen != CID_LEN || static_cast<size_t>(end - p) < CID_LEN + 16) return -1;
    size_t slot = static_cast<size_t>(seq & 3u);
    memcpy(ctx->conn->backup_cids[slot].bytes, p, CID_LEN);
    p += CID_LEN;
    memcpy(ctx->conn->stateless_reset_tokens[slot], p, 16);
    p += 16;
    ctx->conn->state_digest = glorp_fnv1a64_bytes(ctx->conn->state_digest, ctx->conn->backup_cids[slot].bytes, CID_LEN);
    ctx->decoded_count++;
    [[clang::musttail]] return dispatch_frame(ctx, p, end);
}

__attribute__((noinline))
static int32_t handle_path_frames(FrameCtx *ctx, const uint8_t *p, const uint8_t *end) {
    uint8_t ftype = ctx->cur_ftype;
    if (static_cast<size_t>(end - p) < 8) return -1;
    if (ftype == 0x1a) {
        // PATH_CHALLENGE received -> store token for PATH_RESPONSE echo
        memcpy(ctx->conn->migrating_path.challenge_data, p, 8);
        ctx->conn->migrating_path.challenge_pending = true;
    } else {
        // PATH_RESPONSE received -> verify echo via Wasm 3.0 guarded exception check!
        int cmp = memcmp(ctx->conn->migrating_path.challenge_data, p, 8);
        int32_t fault = quic_guarded_check(GUARD_PATH_CHALLENGE, cmp, 0);
        if (fault != 0) return -fault;
        ctx->conn->migrating_path.validated = true;
        ctx->conn->migrating_path.challenge_pending = false;
        ctx->conn->active_path.validated = true;
        ctx->conn->active_path.migrations_done++;
    }
    ctx->conn->state_digest = glorp_fnv1a64_bytes(ctx->conn->state_digest, p, 8);
    p += 8;
    ctx->decoded_count++;
    [[clang::musttail]] return dispatch_frame(ctx, p, end);
}

static int32_t dispatch_frame(FrameCtx *ctx, const uint8_t *p, const uint8_t *end) {
    if (p >= end) {
        return 0;
    }
    uint8_t ftype = *p++;
    ctx->cur_ftype = ftype;
    if (ftype == 0x00) {
        [[clang::musttail]] return handle_padding(ctx, p, end);
    }
    if (ftype == 0x01) { // PING
        ctx->decoded_count++;
        [[clang::musttail]] return dispatch_frame(ctx, p, end);
    }
    if (ftype == 0x02) {
        [[clang::musttail]] return handle_ack(ctx, p, end);
    }
    if (ftype == 0x06) {
        [[clang::musttail]] return handle_crypto(ctx, p, end);
    }
    if (ftype >= 0x08 && ftype <= 0x0f) {
        [[clang::musttail]] return handle_stream(ctx, p, end);
    }
    if (ftype == 0x10) { // MAX_DATA
        uint64_t md = 0;
        size_t c = varint_decode(p, static_cast<size_t>(end - p), &md);
        if (!c) return -1;
        ctx->conn->conn_max_data = md;
        ctx->decoded_count++;
        [[clang::musttail]] return dispatch_frame(ctx, p + c, end);
    }
    if (ftype == 0x18) {
        [[clang::musttail]] return handle_new_cid(ctx, p, end);
    }
    if (ftype == 0x19) { // RETIRE_CONNECTION_ID
        uint64_t seq = 0;
        size_t c = varint_decode(p, static_cast<size_t>(end - p), &seq);
        if (!c) return -1;
        ctx->conn->retired_cid_count++;
        ctx->conn->state_digest = glorp_fnv1a64_u64(ctx->conn->state_digest, 0x190000ULL | seq);
        ctx->decoded_count++;
        [[clang::musttail]] return dispatch_frame(ctx, p + c, end);
    }
    if (ftype == 0x1a || ftype == 0x1b) {
        [[clang::musttail]] return handle_path_frames(ctx, p, end);
    }
    if (ftype == 0x1c) { // CONNECTION_CLOSE
        uint64_t ec = 0, ft = 0, rlen = 0;
        size_t c = varint_decode(p, static_cast<size_t>(end - p), &ec);
        if (!c) return -1;
        p += c;
        c = varint_decode(p, static_cast<size_t>(end - p), &ft);
        if (!c) return -1;
        p += c;
        c = varint_decode(p, static_cast<size_t>(end - p), &rlen);
        if (!c || static_cast<size_t>(end - p) < rlen) return -1;
        p += c + rlen;
        ctx->conn->closed = true;
        ctx->conn->close_error_code = ec;
        ctx->decoded_count++;
        [[clang::musttail]] return dispatch_frame(ctx, p, end);
    }
    if (ftype == 0x1e) { // HANDSHAKE_DONE
        ctx->conn->handshake_done = true;
        ctx->conn->state_digest = glorp_fnv1a64_u64(ctx->conn->state_digest, 0x1e1e1e1eULL);
        ctx->decoded_count++;
        [[clang::musttail]] return dispatch_frame(ctx, p, end);
    }
    return -1;
}

int32_t decode_frames_tailcall(QuicConn &conn, KeySpace space,
                               const uint8_t *buf, size_t len, uint32_t *out_frames) {
    FrameCtx ctx;
    ctx.conn = &conn;
    ctx.space = space;
    ctx.decoded_count = 0;
    int32_t rc = dispatch_frame(&ctx, buf, buf + len);
    conn.frames_decoded += ctx.decoded_count;
    if (out_frames) *out_frames = ctx.decoded_count;
    return rc;
}

} // namespace quicv2
