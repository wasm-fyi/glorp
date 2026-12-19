#include "rtmp.hpp"

namespace rtmp {

static inline uint16_t read_be16(const uint8_t *p) {
    return (uint16_t)((uint16_t(p[0]) << 8) | uint16_t(p[1]));
}

static inline uint32_t read_be32(const uint8_t *p) {
    return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) |
           (uint32_t(p[2]) << 8) | uint32_t(p[3]);
}

static inline double read_be_f64(const uint8_t *p) {
    uint64_t u = (uint64_t(p[0]) << 56) | (uint64_t(p[1]) << 48) |
                 (uint64_t(p[2]) << 40) | (uint64_t(p[3]) << 32) |
                 (uint64_t(p[4]) << 24) | (uint64_t(p[5]) << 16) |
                 (uint64_t(p[6]) << 8) | uint64_t(p[7]);
    double d = 0.0;
    memcpy(&d, &u, sizeof(d));
    return d;
}

static void decode_prop_list(const uint8_t *data, uint32_t len, uint32_t &pos,
                             uint32_t depth, uint32_t hint_count,
                             Amf0Prop **out_props, uint32_t *out_count) {
    uint32_t cap = hint_count > 8 ? hint_count : 8;
    if (cap > 64) cap = 64;
    Amf0Prop *props = (Amf0Prop *)glorp_malloc(cap * sizeof(Amf0Prop));
    uint32_t n = 0;

    while (true) {
        if (pos + 3 <= len && data[pos] == 0x00 && data[pos + 1] == 0x00 &&
            data[pos + 2] == uint8_t(Amf0Type::ObjectEnd)) {
            pos += 3;
            break;
        }
        if (pos + 2 > len) {
            rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
        }
        uint16_t klen = read_be16(data + pos);
        pos += 2;
        if (pos + klen > len) {
            rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
        }
        const char *key = (const char *)(data + pos);
        pos += klen;

        if (n == cap) {
            uint32_t new_cap = cap * 2;
            if (new_cap > 256) {
                rtmp_throw_proto_err(int32_t(ProtoErr::Amf0DepthLimit), int32_t(pos));
            }
            props = (Amf0Prop *)glorp_realloc(props, new_cap * sizeof(Amf0Prop));
            cap = new_cap;
        }
        props[n].key_len = klen;
        props[n].key = key;
        decode_amf0_value(data, len, pos, depth + 1, &props[n].val);
        n++;
    }

    *out_props = props;
    *out_count = n;
}

bool decode_amf0_value(const uint8_t *data, uint32_t len, uint32_t &pos,
                       uint32_t depth, Amf0Val *out) {
    if (depth > MAX_AMF_DEPTH) {
        rtmp_throw_proto_err(int32_t(ProtoErr::Amf0DepthLimit), int32_t(pos));
    }
    if (pos >= len) {
        rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
    }
    memset(out, 0, sizeof(*out));
    uint8_t marker = data[pos++];
    out->type = Amf0Type(marker);

    switch (out->type) {
        case Amf0Type::Number: {
            if (pos + 8 > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            out->dval = read_be_f64(data + pos);
            pos += 8;
            return true;
        }
        case Amf0Type::Boolean: {
            if (pos + 1 > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            out->bval = data[pos++] != 0;
            return true;
        }
        case Amf0Type::String: {
            if (pos + 2 > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            uint16_t slen = read_be16(data + pos);
            pos += 2;
            if (pos + slen > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            out->str_len = slen;
            out->str = (const char *)(data + pos);
            pos += slen;
            return true;
        }
        case Amf0Type::LongString: {
            if (pos + 4 > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            uint32_t slen = read_be32(data + pos);
            pos += 4;
            if (slen > len - pos) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            out->str_len = slen;
            out->str = (const char *)(data + pos);
            pos += slen;
            return true;
        }
        case Amf0Type::Null:
        case Amf0Type::Undefined:
            return true;
        case Amf0Type::Reference: {
            if (pos + 2 > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            out->ref_idx = read_be16(data + pos);
            pos += 2;
            return true;
        }
        case Amf0Type::Date: {
            if (pos + 10 > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            out->dval = read_be_f64(data + pos);
            out->tz = int16_t(read_be16(data + pos + 8));
            pos += 10;
            return true;
        }
        case Amf0Type::Object: {
            decode_prop_list(data, len, pos, depth, 8, &out->props, &out->count);
            return true;
        }
        case Amf0Type::EcmaArray: {
            if (pos + 4 > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            uint32_t hint = read_be32(data + pos);
            pos += 4;
            decode_prop_list(data, len, pos, depth, hint, &out->props, &out->count);
            return true;
        }
        case Amf0Type::StrictArray: {
            if (pos + 4 > len) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            uint32_t cnt = read_be32(data + pos);
            pos += 4;
            if (cnt > 256 || cnt > len - pos) {
                rtmp_throw_proto_err(int32_t(ProtoErr::TruncatedAmf0), int32_t(pos));
            }
            out->count = cnt;
            out->elems = (Amf0Val *)glorp_malloc(cnt * sizeof(Amf0Val));
            for (uint32_t i = 0; i < cnt; i++) {
                decode_amf0_value(data, len, pos, depth + 1, &out->elems[i]);
            }
            return true;
        }
        default:
            rtmp_throw_proto_err(int32_t(ProtoErr::BadAmf0Marker), int32_t(pos - 1));
            return false;
    }
}

uint64_t hash_amf0_value(const Amf0Val &v, uint64_t seed) {
    uint64_t h = XXH64(&v.type, sizeof(v.type), seed);
    switch (v.type) {
        case Amf0Type::Number: {
            uint64_t bits = 0;
            memcpy(&bits, &v.dval, sizeof(bits));
            return XXH64(&bits, sizeof(bits), h);
        }
        case Amf0Type::Boolean: {
            uint8_t b = v.bval ? 1 : 0;
            return XXH64(&b, 1, h);
        }
        case Amf0Type::String:
        case Amf0Type::LongString:
            return XXH64(v.str, v.str_len, h ^ v.str_len);
        case Amf0Type::Date: {
            uint64_t bits = 0;
            memcpy(&bits, &v.dval, sizeof(bits));
            h = XXH64(&bits, sizeof(bits), h);
            return XXH64(&v.tz, sizeof(v.tz), h);
        }
        case Amf0Type::Reference:
            return XXH64(&v.ref_idx, sizeof(v.ref_idx), h);
        case Amf0Type::Object:
        case Amf0Type::EcmaArray: {
            h ^= uint64_t(v.count) * 0x9E3779B97F4A7C15ULL;
            for (uint32_t i = 0; i < v.count; i++) {
                h = XXH64(v.props[i].key, v.props[i].key_len, h);
                h = hash_amf0_value(v.props[i].val, h);
            }
            return h;
        }
        case Amf0Type::StrictArray: {
            h ^= uint64_t(v.count) * 0xBF58476D1CE4E5B9ULL;
            for (uint32_t i = 0; i < v.count; i++) {
                h = hash_amf0_value(v.elems[i], h);
            }
            return h;
        }
        default:
            return h;
    }
}

void decode_amf0_command(RtmpSession *sess, uint8_t msg_type,
                         const uint8_t *payload, uint32_t len) {
    uint32_t pos = 0;
    uint64_t h = sess->digest ^ uint64_t(msg_type);
    while (pos < len) {
        Amf0Val val;
        decode_amf0_value(payload, len, pos, 0, &val);
        sess->amf_cmds_decoded++;
        if (val.type == Amf0Type::Object || val.type == Amf0Type::EcmaArray) {
            sess->amf_props_decoded += val.count;
        }
        h = hash_amf0_value(val, h);
    }
    sess->digest = h;
}

} // namespace rtmp
