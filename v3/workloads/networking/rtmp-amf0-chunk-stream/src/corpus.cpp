#include "rtmp.hpp"

namespace rtmp {

struct Writer {
    uint8_t *buf;
    uint32_t len;
    uint32_t cap;

    void ensure(uint32_t extra) {
        if (len + extra <= cap) return;
        uint32_t ncap = cap ? cap * 2 : 4096;
        while (ncap < len + extra) ncap *= 2;
        buf = (uint8_t *)glorp_realloc(buf, ncap);
        cap = ncap;
    }

    void u8(uint8_t v) { ensure(1); buf[len++] = v; }
    void be16(uint16_t v) { ensure(2); buf[len++] = uint8_t(v >> 8); buf[len++] = uint8_t(v); }
    void be24(uint32_t v) {
        ensure(3);
        buf[len++] = uint8_t(v >> 16);
        buf[len++] = uint8_t(v >> 8);
        buf[len++] = uint8_t(v);
    }
    void be32(uint32_t v) {
        ensure(4);
        buf[len++] = uint8_t(v >> 24);
        buf[len++] = uint8_t(v >> 16);
        buf[len++] = uint8_t(v >> 8);
        buf[len++] = uint8_t(v);
    }
    void le32(uint32_t v) {
        ensure(4);
        buf[len++] = uint8_t(v);
        buf[len++] = uint8_t(v >> 8);
        buf[len++] = uint8_t(v >> 16);
        buf[len++] = uint8_t(v >> 24);
    }
    void bytes(const void *src, uint32_t n) {
        ensure(n);
        memcpy(buf + len, src, n);
        len += n;
    }
    void amf_str(const char *s) {
        uint16_t n = uint16_t(strlen(s));
        u8(uint8_t(Amf0Type::String));
        be16(n);
        bytes(s, n);
    }
    void amf_key(const char *s) {
        uint16_t n = uint16_t(strlen(s));
        be16(n);
        bytes(s, n);
    }
    void amf_num(double d) {
        u8(uint8_t(Amf0Type::Number));
        uint64_t u = 0;
        memcpy(&u, &d, sizeof(u));
        be32(uint32_t(u >> 32));
        be32(uint32_t(u));
    }
    void amf_bool(bool b) {
        u8(uint8_t(Amf0Type::Boolean));
        u8(b ? 1 : 0);
    }
    void amf_null() { u8(uint8_t(Amf0Type::Null)); }
    void amf_obj_end() { u8(0x00); u8(0x00); u8(uint8_t(Amf0Type::ObjectEnd)); }
};

static void emit_chunked_msg(Writer &w, uint32_t csid, uint8_t fmt_first,
                             uint32_t ts_or_delta, uint8_t msg_type,
                             uint32_t msid, const uint8_t *payload, uint32_t plen,
                             uint32_t chunk_size, bool force_ext_ts) {
    uint32_t off = 0;
    bool first = true;
    while (off < plen || first) {
        uint8_t fmt = first ? fmt_first : 3;
        if (csid < 64) {
            w.u8(uint8_t((fmt << 6) | csid));
        } else if (csid < 320) {
            w.u8(uint8_t(fmt << 6));
            w.u8(uint8_t(csid - 64));
        } else {
            w.u8(uint8_t((fmt << 6) | 1));
            uint32_t v = csid - 64;
            w.u8(uint8_t(v & 0xFF));
            w.u8(uint8_t((v >> 8) & 0xFF));
        }

        uint32_t ts24 = force_ext_ts ? 0xFFFFFFu : ts_or_delta;
        if (fmt == 0) {
            w.be24(ts24);
            w.be24(plen);
            w.u8(msg_type);
            w.le32(msid);
        } else if (fmt == 1) {
            w.be24(ts24);
            w.be24(plen);
            w.u8(msg_type);
        } else if (fmt == 2) {
            w.be24(ts24);
        }
        if (force_ext_ts) {
            w.be32(ts_or_delta);
        }
        uint32_t take = plen - off;
        if (take > chunk_size) take = chunk_size;
        if (take > 0) {
            w.bytes(payload + off, take);
            off += take;
        }
        first = false;
        if (plen == 0) break;
    }
}

RtmpCorpus build_ingest_corpus(uint64_t seed) {
    Writer stream{};
    uint32_t cap_slices = 64;
    uint32_t *offs = (uint32_t *)glorp_malloc(cap_slices * sizeof(uint32_t));
    uint32_t *lens = (uint32_t *)glorp_malloc(cap_slices * sizeof(uint32_t));
    uint32_t nslices = 0;

    auto push_slice = [&](uint32_t start) {
        if (nslices == cap_slices) {
            cap_slices *= 2;
            offs = (uint32_t *)glorp_realloc(offs, cap_slices * sizeof(uint32_t));
            lens = (uint32_t *)glorp_realloc(lens, cap_slices * sizeof(uint32_t));
        }
        offs[nslices] = start;
        lens[nslices] = stream.len - start;
        nslices++;
    };

    // Slice 0: Control messages + NetConnection connect (AMF0 Object)
    {
        uint32_t s0 = stream.len;
        uint8_t set_cs[4] = {0x00, 0x00, 0x02, 0x00}; // 512 bytes
        emit_chunked_msg(stream, 2, 0, 0, uint8_t(MsgType::SetChunkSize), 0, set_cs, 4, 128, false);

        uint8_t win_ack[4] = {0x00, 0x26, 0x25, 0xA0};
        emit_chunked_msg(stream, 2, 1, 10, uint8_t(MsgType::WindowAckSize), 0, win_ack, 4, 512, false);

        Writer amf{};
        amf.amf_str("connect");
        amf.amf_num(1.0);
        amf.u8(uint8_t(Amf0Type::Object));
        amf.amf_key("app"); amf.amf_str("live/ingest");
        amf.amf_key("flashVer"); amf.amf_str("FMLE/3.0");
        amf.amf_key("tcUrl"); amf.amf_str("rtmp://ingest.glorp.net/live");
        amf.amf_key("fpad"); amf.amf_bool(false);
        amf.amf_key("capabilities"); amf.amf_num(239.0);
        amf.amf_key("audioCodecs"); amf.amf_num(3575.0);
        amf.amf_key("videoCodecs"); amf.amf_num(252.0);
        amf.amf_key("objectEncoding"); amf.amf_num(0.0);
        amf.amf_obj_end();
        emit_chunked_msg(stream, 3, 0, 0, uint8_t(MsgType::CommandAmf0), 0, amf.buf, amf.len, 512, false);

        // releaseStream, FCPublish, createStream with fmt=1/2
        Writer cmd2{};
        cmd2.amf_str("releaseStream"); cmd2.amf_num(2.0); cmd2.amf_null(); cmd2.amf_str("stream_4k_hdr");
        emit_chunked_msg(stream, 3, 1, 15, uint8_t(MsgType::CommandAmf0), 0, cmd2.buf, cmd2.len, 512, false);

        Writer cmd3{};
        cmd3.amf_str("createStream"); cmd3.amf_num(3.0); cmd3.amf_null();
        emit_chunked_msg(stream, 3, 1, 12, uint8_t(MsgType::CommandAmf0), 0, cmd3.buf, cmd3.len, 512, false);

        // Extended-csid=340 publish command
        Writer cmd4{};
        cmd4.amf_str("publish"); cmd4.amf_num(4.0); cmd4.amf_null();
        cmd4.amf_str("stream_4k_hdr"); cmd4.amf_str("live");
        emit_chunked_msg(stream, 340, 0, 20, uint8_t(MsgType::CommandAmf0), 1, cmd4.buf, cmd4.len, 512, false);
        push_slice(s0);
    }

    // Slice 1: @setDataFrame / onMetaData (AMF0 EcmaArray + StrictArray + Date) with fmt=3 continuation
    {
        uint32_t s1 = stream.len;
        Writer meta{};
        meta.amf_str("@setDataFrame");
        meta.amf_str("onMetaData");
        meta.u8(uint8_t(Amf0Type::EcmaArray));
        meta.be32(7);
        meta.amf_key("width"); meta.amf_num(1920.0);
        meta.amf_key("height"); meta.amf_num(1080.0);
        meta.amf_key("framerate"); meta.amf_num(60.0);
        meta.amf_key("videocodecid"); meta.amf_num(7.0);
        meta.amf_key("audiocodecid"); meta.amf_num(10.0);
        meta.amf_key("keyframes");
        meta.u8(uint8_t(Amf0Type::StrictArray));
        meta.be32(4);
        meta.amf_num(0.0); meta.amf_num(2000.0); meta.amf_num(4000.0); meta.amf_num(6000.0);
        meta.amf_key("timestamp");
        meta.u8(uint8_t(Amf0Type::Date));
        uint64_t ts_bits = 0x4279200000000000ULL;
        meta.be32(uint32_t(ts_bits >> 32)); meta.be32(uint32_t(ts_bits));
        meta.be16(0);
        meta.amf_obj_end();

        // Force SetChunkSize = 96 so onMetaData splits into multiple fmt=3 chunks!
        uint8_t cs96[4] = {0x00, 0x00, 0x00, 0x60};
        emit_chunked_msg(stream, 2, 1, 5, uint8_t(MsgType::SetChunkSize), 0, cs96, 4, 512, false);
        emit_chunked_msg(stream, 4, 0, 0x01020304u, uint8_t(MsgType::DataAmf0), 1,
                         meta.buf, meta.len, 96, true);
        push_slice(s1);
    }

    // Slices 2..25: Interleaved audio (csid=6) + video (csid=7) + periodic AMF0 cuePoints (csid=85)
    uint64_t rng = seed;
    uint8_t payload_buf[2048];
    for (uint32_t f = 0; f < 24; f++) {
        uint32_t sf = stream.len;
        if (f == 8) {
            uint8_t cs256[4] = {0x00, 0x00, 0x01, 0x00};
            emit_chunked_msg(stream, 2, 2, 16, uint8_t(MsgType::SetChunkSize), 0, cs256, 4, 96, false);
        }
        uint32_t chunk_sz = (f < 8) ? 96 : 256;

        // Audio frame
        uint32_t alen = 180 + uint32_t(glorp_splitmix64(&rng) % 160);
        for (uint32_t i = 0; i < alen; i += 8) {
            uint64_t r = glorp_splitmix64(&rng);
            uint32_t cp = (alen - i < 8) ? (alen - i) : 8;
            memcpy(payload_buf + i, &r, cp);
        }
        emit_chunked_msg(stream, 6, (f == 0) ? 0 : ((f % 3 == 0) ? 1 : 2),
                         (f == 0) ? 100 : 21, uint8_t(MsgType::Audio), 1,
                         payload_buf, alen, chunk_sz, false);

        // Video frame (larger, splits across chunks with fmt=3)
        uint32_t vlen = 480 + uint32_t(glorp_splitmix64(&rng) % 900);
        for (uint32_t i = 0; i < vlen; i += 8) {
            uint64_t r = glorp_splitmix64(&rng);
            uint32_t cp = (vlen - i < 8) ? (vlen - i) : 8;
            memcpy(payload_buf + i, &r, cp);
        }
        emit_chunked_msg(stream, 7, (f == 0) ? 0 : 1,
                         (f == 0) ? 100 : 16, uint8_t(MsgType::Video), 1,
                         payload_buf, vlen, chunk_sz, (f == 15));

        if (f % 6 == 0) {
            Writer cue{};
            cue.amf_str("onCuePoint");
            cue.u8(uint8_t(Amf0Type::Object));
            cue.amf_key("name"); cue.amf_str("ad_break");
            cue.amf_key("time"); cue.amf_num(double(f * 33.3));
            cue.amf_key("seq"); cue.amf_num(double(f));
            cue.amf_obj_end();
            emit_chunked_msg(stream, 85, (f == 0) ? 0 : 1, 33, uint8_t(MsgType::DataAmf0),
                             1, cue.buf, cue.len, chunk_sz, false);
        }
        push_slice(sf);
    }

    // Adversarial slices exercising Wasm 3.0 try_table exception unwinding:
    // 1. Invalid SetChunkSize (0x80000010)
    {
        uint32_t sb = stream.len;
        uint8_t bad_cs[4] = {0x80, 0x00, 0x00, 0x10};
        emit_chunked_msg(stream, 2, 1, 1, uint8_t(MsgType::SetChunkSize), 0, bad_cs, 4, 256, false);
        push_slice(sb);
    }
    // 2. Invalid AMF0 marker (0x7F)
    {
        uint32_t sb = stream.len;
        uint8_t bad_amf[5] = {uint8_t(Amf0Type::String), 0x00, 0x01, 'x', 0x7F};
        emit_chunked_msg(stream, 3, 1, 5, uint8_t(MsgType::CommandAmf0), 0, bad_amf, 5, 256, false);
        push_slice(sb);
    }
    // 3. Truncated chunk header
    {
        uint32_t sb = stream.len;
        stream.u8(0x03); // fmt=0, csid=3, but missing 11-byte header
        stream.u8(0x00);
        stream.u8(0x01);
        push_slice(sb);
    }
    // 4. Excessive AMF0 object nesting (> MAX_AMF_DEPTH)
    {
        uint32_t sb = stream.len;
        Writer deep{};
        for (uint32_t d = 0; d < 16; d++) {
            deep.u8(uint8_t(Amf0Type::Object));
            deep.amf_key("n");
        }
        deep.amf_null();
        for (uint32_t d = 0; d < 16; d++) deep.amf_obj_end();
        emit_chunked_msg(stream, 3, 1, 5, uint8_t(MsgType::CommandAmf0), 0, deep.buf, deep.len, 512, false);
        push_slice(sb);
    }

    return RtmpCorpus{stream.buf, stream.len, offs, lens, nslices};
}

} // namespace rtmp
