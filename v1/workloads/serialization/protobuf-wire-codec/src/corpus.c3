module corpus;
import mem;
import wire;
import schema;
import unknown;
import codec;

struct Rng {
    ulong state;
}

fn void rng_init(Rng* rng, ulong seed) {
    rng.state = seed ^ 0x9e3779b97f4a7c15;
    if (rng.state == 0) rng.state = 0xdeadbeefcafebabe;
}

fn ulong rng_next(Rng* rng) {
    ulong x = rng.state;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    rng.state = x;
    return x * 0x2545f4914f6cdd1d;
}

fn void make_ident(char* out, usz len, Rng* rng, char prefix) {
    const char[16] ALPHA = {
        'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h',
        'i', 'j', 'k', 'm', 'n', 'p', 'q', 'r'
    };
    if (len == 0) return;
    out[0] = prefix;
    for (usz i = 1; i < len; i++) {
        out[i] = ALPHA[(usz)(rng_next(rng) & 15)];
    }
}

fn DynamicMessage* build_kv(Rng* rng, uint variant) {
    DynamicMessage* kv = codec::msg_new(schema::MSG_KEY_VALUE);
    if (kv == null) return null;
    char[24] kbuf;
    usz klen = 6 + (usz)(rng_next(rng) % 14);
    make_ident(&kbuf[0], klen, rng, 'k');
    codec::msg_set_bytes(kv, 1, &kbuf[0], klen);

    switch (variant % 6) {
        case 0:
            char[32] vbuf;
            usz vlen = 4 + (usz)(rng_next(rng) % 24);
            make_ident(&vbuf[0], vlen, rng, 'v');
            codec::msg_set_bytes(kv, 2, &vbuf[0], vlen);
        case 1:
            codec::msg_set_u64(kv, 3, rng_next(rng));
        case 2:
            long sv = (long)rng_next(rng);
            if ((variant & 1) != 0) sv = -((sv & 0x3fffff) + 1);
            codec::msg_set_u64(kv, 4, (ulong)sv);
        case 3:
            double dv = (double)((long)(rng_next(rng) % 100000) - 50000) / 137.5;
            codec::msg_set_u64(kv, 5, codec::f64_to_bits(dv));
        case 4:
            char[20] bbuf;
            usz blen = 3 + (usz)(rng_next(rng) % 17);
            for (usz i = 0; i < blen; i++) bbuf[i] = (char)(rng_next(rng) & 0xff);
            codec::msg_set_bytes(kv, 6, &bbuf[0], blen);
        default:
            codec::msg_set_u64(kv, 7, rng_next(rng) & 1);
    }
    return kv;
}

fn DynamicMessage* build_histogram(Rng* rng) {
    DynamicMessage* h = codec::msg_new(schema::MSG_HISTOGRAM);
    if (h == null) return null;
    usz nb = 8 + (usz)(rng_next(rng) % 12);
    double bound = 0.25;
    for (usz i = 0; i < nb; i++) {
        codec::msg_add_u64(h, 1, rng_next(rng) % 500000);
        codec::msg_add_u64(h, 2, codec::f64_to_bits(bound));
        bound *= 1.625;
    }
    long base_ns = 1700000000000000000 + (long)(rng_next(rng) & 0xfffffff);
    codec::msg_set_u64(h, 3, (ulong)base_ns);
    int scale = (int)(rng_next(rng) % 17) - 8;
    codec::msg_set_u64(h, 4, (ulong)(uint)scale);
    codec::msg_set_u64(h, 5, rng_next(rng) & 0xffffffff);
    return h;
}

fn DynamicMessage* build_resource(Rng* rng) {
    DynamicMessage* res = codec::msg_new(schema::MSG_RESOURCE_INFO);
    if (res == null) return null;
    char[20] host;
    make_ident(&host[0], 14, rng, 'h');
    codec::msg_set_bytes(res, 1, &host[0], 14);
    char[12] region;
    make_ident(&region[0], 9, rng, 'r');
    codec::msg_set_bytes(res, 2, &region[0], 9);
    codec::msg_set_u64(res, 3, 1000 + (rng_next(rng) % 60000));
    usz ntags = 2 + (usz)(rng_next(rng) % 4);
    for (usz i = 0; i < ntags; i++) {
        codec::msg_add_submsg(res, 4, build_kv(rng, (uint)i));
    }
    // Include negative int32 values in packed repeated int32 (10-byte varints!)
    codec::msg_add_u64(res, 5, (ulong)(uint)(-1));
    codec::msg_add_u64(res, 5, (ulong)(uint)(0));
    codec::msg_add_u64(res, 5, (ulong)(uint)(3));
    codec::msg_add_u64(res, 5, (ulong)(uint)(-42));
    return res;
}

fn DynamicMessage* build_span_v2(Rng* rng, uint idx) {
    DynamicMessage* sp = codec::msg_new(schema::MSG_TRACE_SPAN_V2);
    if (sp == null) return null;
    codec::msg_set_u64(sp, 1, rng_next(rng));
    codec::msg_set_u64(sp, 2, rng_next(rng));

    char[16] tid;
    for (usz i = 0; i < 16; i++) tid[i] = (char)(rng_next(rng) & 0xff);
    codec::msg_set_bytes(sp, 3, &tid[0], 16);

    char[28] op;
    usz olen = 8 + (usz)(rng_next(rng) % 16);
    make_ident(&op[0], olen, rng, 'o');
    codec::msg_set_bytes(sp, 4, &op[0], olen);

    codec::msg_set_u64(sp, 5, 1700000000000000000 + (rng_next(rng) & 0x3fffffff));
    long dur = (long)(rng_next(rng) % 2000000) - 500000;
    codec::msg_set_u64(sp, 6, (ulong)dur);
    codec::msg_set_u64(sp, 7, rng_next(rng) % 4);

    usz nattrs = 3 + (usz)(rng_next(rng) % 4);
    for (usz i = 0; i < nattrs; i++) {
        codec::msg_add_submsg(sp, 8, build_kv(rng, idx + (uint)i));
    }
    codec::msg_set_submsg(sp, 9, build_histogram(rng));

    // Packed repeated sint32 (zigzag deltas)
    usz ndeltas = 10 + (usz)(rng_next(rng) % 10);
    for (usz i = 0; i < ndeltas; i++) {
        int d = (int)(rng_next(rng) % 4096) - 2048;
        codec::msg_add_u64(sp, 10, (ulong)(uint)d);
    }

    // Unpacked repeated fixed32
    usz nsamp = 3 + (usz)(rng_next(rng) % 5);
    for (usz i = 0; i < nsamp; i++) {
        codec::msg_add_u64(sp, 11, rng_next(rng) & 0xffffffff);
    }

    // v2-only fields (12..15)
    codec::msg_set_u64(sp, 12, 100000 + (rng_next(rng) & 0xfffffff));
    char[24] bag;
    usz blen = 8 + (usz)(rng_next(rng) % 16);
    for (usz i = 0; i < blen; i++) bag[i] = (char)(rng_next(rng) & 0xff);
    codec::msg_set_bytes(sp, 13, &bag[0], blen);
    for (usz i = 0; i < 6; i++) {
        long ms = (long)(rng_next(rng) % 10000000) - 2000000;
        codec::msg_add_u64(sp, 14, (ulong)ms);
    }
    codec::msg_set_submsg(sp, 15, build_resource(rng));

    // Attach an unknown deprecated SGROUP/EGROUP field (field #77) on every even span!
    if ((idx & 1) == 0) {
        char[48] grp_buf;
        WireWriter gw;
        wire::writer_init(&gw, &grp_buf[0], 48);
        wire::write_tag(&gw, 77, wire::WIRE_SGROUP);
        wire::write_tag(&gw, 1, wire::WIRE_VARINT);
        wire::write_varint64(&gw, 4242 + (ulong)idx);
        wire::write_tag(&gw, 2, wire::WIRE_I32);
        wire::write_fixed32(&gw, 0x13572468 ^ idx);
        wire::write_tag(&gw, 77, wire::WIRE_EGROUP);
        unknown::unknown_append_raw(&sp.unknowns, 77, wire::WIRE_SGROUP, &grp_buf[0], gw.pos);
    }

    return sp;
}

fn DynamicMessage* build_batch_v2(ulong seed) {
    Rng rng;
    rng_init(&rng, seed);

    DynamicMessage* batch = codec::msg_new(schema::MSG_TELEMETRY_V2);
    if (batch == null) return null;
    codec::msg_set_u64(batch, 1, rng_next(&rng));
    codec::msg_set_u64(batch, 2, 2);

    usz n_env = 4;
    for (usz e = 0; e < n_env; e++) {
        DynamicMessage* env = codec::msg_new(schema::MSG_SERVICE_ENV_V2);
        char[20] svc;
        make_ident(&svc[0], 12, &rng, 's');
        codec::msg_set_bytes(env, 1, &svc[0], 12);
        int ver = (int)(rng_next(&rng) % 200) - 50;
        codec::msg_set_u64(env, 2, (ulong)(uint)ver);

        usz n_spans = 4;
        for (usz s = 0; s < n_spans; s++) {
            codec::msg_add_submsg(env, 3, build_span_v2(&rng, (uint)(e * 8 + s)));
        }
        codec::msg_set_submsg(env, 4, build_resource(&rng));

        // Alternate oneof auth arms (5 = token string, 6 = cert_fp fixed64)
        if ((e & 1) == 0) {
            char[24] tok;
            make_ident(&tok[0], 20, &rng, 't');
            codec::msg_set_bytes(env, 5, &tok[0], 20);
        } else {
            codec::msg_set_u64(env, 6, rng_next(&rng));
        }

        // v2-only fields (7 = packed float load_avg, 8 = bool priority_route)
        for (usz i = 0; i < 4; i++) {
            float la = (float)(rng_next(&rng) % 1000) / 100.0f;
            codec::msg_add_u64(env, 7, (ulong)codec::f32_to_bits(la));
        }
        codec::msg_set_u64(env, 8, (e == 0 || e == 2) ? 1 : 0);

        codec::msg_add_submsg(batch, 3, env);
    }

    for (usz i = 0; i < 16; i++) {
        codec::msg_add_u64(batch, 4, rng_next(&rng) & 0xffffffff);
    }
    for (usz i = 0; i < 4; i++) {
        codec::msg_add_submsg(batch, 5, build_kv(&rng, (uint)i + 10));
    }
    // Negative int32 field (tests 10-byte sign-extended varint)
    codec::msg_set_u64(batch, 6, (ulong)(uint)(-123456));

    return batch;
}

// Official Protobuf binary encoding conformance vectors
fn bool verify_spec_vectors() {
    // 1. Official spec varint 150 -> field 1: 08 96 01
    {
        char[16] buf;
        WireWriter w;
        wire::writer_init(&w, &buf[0], 16);
        wire::write_tag(&w, 1, wire::WIRE_VARINT);
        wire::write_varint64(&w, 150);
        if (w.pos != 3 || buf[0] != 0x08 || buf[1] != 0x96 || buf[2] != 0x01) return false;

        WireReader r;
        wire::reader_init(&r, &buf[0], w.pos);
        uint f = 0;
        uint wt = 0;
        if (!wire::read_tag(&r, &f, &wt) || f != 1 || wt != wire::WIRE_VARINT) return false;
        if (wire::read_varint64(&r) != 150 || r.err) return false;
    }

    // 2. Official spec ZigZag mapping
    if (wire::zigzag32_encode(0) != 0) return false;
    if (wire::zigzag32_encode(-1) != 1) return false;
    if (wire::zigzag32_encode(1) != 2) return false;
    if (wire::zigzag32_encode(-2) != 3) return false;
    if (wire::zigzag32_encode(2147483647) != 4294967294) return false;
    if (wire::zigzag32_encode(-2147483648) != 4294967295) return false;
    if (wire::zigzag32_decode(4294967295) != -2147483648) return false;
    if (wire::zigzag64_encode(-1) != 1) return false;
    if (wire::zigzag64_decode(wire::zigzag64_encode(-9876543210123)) != -9876543210123) return false;

    // 3. Negative int32 must encode as 10-byte varint: ff ff ff ff ff ff ff ff ff 01 for -1
    {
        char[16] buf;
        WireWriter w;
        wire::writer_init(&w, &buf[0], 16);
        wire::write_varint32_signed(&w, -1);
        if (w.pos != 10 || buf[9] != 0x01) return false;
        for (usz i = 0; i < 9; i++) {
            if (buf[i] != 0xff) return false;
        }
        WireReader r;
        wire::reader_init(&r, &buf[0], 10);
        ulong v = wire::read_varint64(&r);
        if (r.err || (int)(uint)v != -1) return false;
    }

    // 4. Official spec string "testing" on field 1 of KeyValue: 0a 07 74 65 73 74 69 6e 67
    {
        char[9] exp = { 0x0a, 0x07, 't', 'e', 's', 't', 'i', 'n', 'g' };
        DynamicMessage* kv = codec::msg_new(schema::MSG_KEY_VALUE);
        char[7] txt = { 't', 'e', 's', 't', 'i', 'n', 'g' };
        codec::msg_set_bytes(kv, 1, &txt[0], 7);
        char[32] out;
        usz olen = 0;
        if (!codec::encode_message(kv, &out[0], 32, &olen)) return false;
        if (olen != 9 || !mem::bytes_equal(&out[0], &exp[0], 9)) return false;
    }

    // 5. Official spec packed repeated [3, 270, 86942] on field 1 of HistogramBucket:
    //    0a 06 03 8e 02 9e a7 05
    {
        char[8] exp = { 0x0a, 0x06, 0x03, 0x8e, 0x02, 0x9e, 0xa7, 0x05 };
        DynamicMessage* h = codec::msg_new(schema::MSG_HISTOGRAM);
        codec::msg_add_u64(h, 1, 3);
        codec::msg_add_u64(h, 1, 270);
        codec::msg_add_u64(h, 1, 86942);
        char[32] out;
        usz olen = 0;
        if (!codec::encode_message(h, &out[0], 32, &olen)) return false;
        if (olen != 8 || !mem::bytes_equal(&out[0], &exp[0], 8)) return false;

        // Also test decoding UNPACKED wire bytes into a REPEATED_PACKED field!
        char[9] unpacked = { 0x08, 0x03, 0x08, 0x8e, 0x02, 0x08, 0x9e, 0xa7, 0x05 };
        DynamicMessage* h2 = codec::msg_new(schema::MSG_HISTOGRAM);
        if (!codec::decode_message(h2, &unpacked[0], 9)) return false;
        if (!codec::messages_equal(h, h2)) return false;
    }

    // 6. Oneof mutual exclusion: setting field 2 (str_val) then field 3 (int_val) clears field 2
    {
        char[32] wire_buf;
        WireWriter w;
        wire::writer_init(&w, &wire_buf[0], 32);
        char[3] s = { 'a', 'b', 'c' };
        wire::write_tag(&w, 2, wire::WIRE_LEN);
        wire::write_len_prefixed(&w, &s[0], 3);
        wire::write_tag(&w, 3, wire::WIRE_VARINT);
        wire::write_varint64(&w, 999);

        DynamicMessage* kv = codec::msg_new(schema::MSG_KEY_VALUE);
        if (!codec::decode_message(kv, &wire_buf[0], w.pos)) return false;
        // Slot 1 is field 2 (str_val), slot 2 is field 3 (int_val)
        if (kv.slots[1].present) return false;
        if (!kv.slots[2].present || kv.slots[2].single.u64_val != 999) return false;
    }

    return true;
}
