module main;

import huffman;
import hpack_table;
import hpack;

huffman::HuffTrie g_trie;
hpack_table::DynamicTable g_enc_dt;
hpack_table::DynamicTable g_dec_dt;
char[16384] g_wire;
char[32768] g_arena;
char[8192] g_str_buf;

fn ulong fnv1a64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a_bytes(ulong h, char* p, usz n) @inline {
    for (usz i = 0; i < n; i++) {
        h ^= (ulong)p[i];
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9E3779B97F4A7C15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

fn bool verify_rfc7541_vectors() {
    // Verify Kraft sum == 2^30 on HUFF_LENS
    ulong kraft = 0;
    for (int i = 0; i < 257; i++) {
        kraft += (1UL << (30 - (int)huffman::HUFF_LENS[i]));
    }
    if (kraft != (1UL << 30)) return false;

    hpack_table::dyn_init(&g_enc_dt, 4096);
    hpack_table::dyn_init(&g_dec_dt, 4096);

    // RFC 7541 Appendix C.4.1: Request 1 with Huffman encoding
    // :method: GET (82), :scheme: http (86), :path: / (84), :authority: www.example.com
    // Expected exact bytes: 82 86 84 41 8c f1 e3 c2 e5 f2 3a 6b a0 ab 90 f4 ff
    hpack::HeaderField[4] req1 = {
        { ":method", 7, "GET", 3, false },
        { ":scheme", 7, "http", 4, false },
        { ":path", 5, "/", 1, false },
        { ":authority", 10, "www.example.com", 15, false },
    };
    usz wlen = hpack::encode_header_block(&g_enc_dt, &req1[0], 4, true, &g_wire[0], 16384);
    const char[17] EXP_C41 = {
        0x82, 0x86, 0x84, 0x41, 0x8c,
        0xf1, 0xe3, 0xc2, 0xe5, 0xf2, 0x3a, 0x6b, 0xa0, 0xab, 0x90, 0xf4, 0xff
    };
    if (wlen != 17) return false;
    for (usz i = 0; i < 17; i++) {
        if (g_wire[i] != EXP_C41[i]) return false;
    }

    hpack::HeaderField[16] dec;
    usz dcnt = 0;
    if (!hpack::decode_header_block(&g_dec_dt, &g_trie, &g_wire[0], wlen, 4096, &dec[0], 16, &dcnt, &g_arena[0], 32768)) {
        return false;
    }
    if (dcnt != 4) return false;
    for (usz i = 0; i < 4; i++) {
        if (!hpack_table::str_eq(dec[i].name, dec[i].name_len, req1[i].name, req1[i].name_len)) return false;
        if (!hpack_table::str_eq(dec[i].val, dec[i].val_len, req1[i].val, req1[i].val_len)) return false;
    }

    // RFC 7541 Appendix C.4.2: Request 2 reusing dynamic table (:authority: www.example.com -> 0xBE)
    // + cache-control: no-cache -> 82 86 84 be 58 86 a8 eb 10 64 9c bf
    hpack::HeaderField[5] req2 = {
        { ":method", 7, "GET", 3, false },
        { ":scheme", 7, "http", 4, false },
        { ":path", 5, "/", 1, false },
        { ":authority", 10, "www.example.com", 15, false },
        { "cache-control", 13, "no-cache", 8, false },
    };
    wlen = hpack::encode_header_block(&g_enc_dt, &req2[0], 5, true, &g_wire[0], 16384);
    const char[13] EXP_C42 = {
        0x82, 0x86, 0x84, 0xbe, 0x58, 0x86, 0xa8, 0xeb, 0x10, 0x64, 0x9c, 0xbf, 0
    };
    if (wlen != 12) return false;
    for (usz i = 0; i < 12; i++) {
        if (g_wire[i] != EXP_C42[i]) return false;
    }
    if (!hpack::decode_header_block(&g_dec_dt, &g_trie, &g_wire[0], wlen, 4096, &dec[0], 16, &dcnt, &g_arena[0], 32768)) {
        return false;
    }
    return dcnt == 5 && hpack_table::str_eq(dec[4].val, dec[4].val_len, "no-cache", 8);
}

fn usz write_ascii(char* dst, usz pos, char* s, usz slen) @inline {
    for (usz i = 0; i < slen; i++) dst[pos + i] = s[i];
    return pos + slen;
}

fn usz write_u32_dec(char* dst, usz pos, uint v) {
    char[12] tmp;
    usz n = 0;
    if (v == 0) tmp[n++] = '0';
    while (v > 0) {
        tmp[n++] = (char)('0' + (v % 10));
        v /= 10;
    }
    while (n > 0) dst[pos++] = tmp[--n];
    return pos;
}

fn ulong benchmark() @export("benchmark") {
    huffman::init_trie(&g_trie);
    if (!verify_rfc7541_vectors()) return 0xDEAD0001;

    hpack_table::dyn_init(&g_enc_dt, 4096);
    hpack_table::dyn_init(&g_dec_dt, 4096);

    const hpack::HeaderCheckFn[2] CHECKERS = {
        &hpack::check_pseudo_header,
        &hpack::check_sensitive_header,
    };

    const char*[4] METHODS = { "GET", "POST", "PUT", "DELETE" };
    const usz[4] METHOD_LENS = { 3, 4, 3, 6 };
    const char*[4] HOSTS = { "api.edge.internal", "cdn.edge.internal", "auth.edge.internal", "telemetry.internal" };
    const usz[4] HOST_LENS = { 17, 17, 18, 18 };
    const char*[4] AGENTS = {
        "grpc-go/1.64.0 (linux/arm64)",
        "envoy-proxy/1.31.2",
        "curl/8.9.1 nghttp2/1.63.0",
        "glorp-h2-client/2.0"
    };
    const usz[4] AGENT_LENS = { 28, 18, 25, 19 };

    ulong h = 14695981039346656037;
    ulong rng = 0x485041434B323032;

    for (uint req = 0; req < 64; req++) {
        usz sp = 0;
        hpack::HeaderField[12] fields;
        usz fcnt = 0;

        ulong r = splitmix64(&rng);
        fields[fcnt++] = { ":method", 7, (char*)METHODS[req & 3], METHOD_LENS[req & 3], false };
        fields[fcnt++] = { ":scheme", 7, "https", 5, false };
        fields[fcnt++] = { ":authority", 10, (char*)HOSTS[(req >> 2) & 3], HOST_LENS[(req >> 2) & 3], false };

        // Dynamic path
        char* path_ptr = &g_str_buf[sp];
        sp = write_ascii(&g_str_buf[0], sp, "/v2/tenants/", 12);
        sp = write_u32_dec(&g_str_buf[0], sp, (uint)(100 + (req % 12)));
        sp = write_ascii(&g_str_buf[0], sp, "/items/", 7);
        sp = write_u32_dec(&g_str_buf[0], sp, (uint)(r & 0x3FF));
        fields[fcnt++] = { ":path", 5, path_ptr, (usz)(&g_str_buf[sp] - path_ptr), false };

        fields[fcnt++] = { "accept-encoding", 15, "gzip, deflate", 13, false };
        fields[fcnt++] = { "user-agent", 10, (char*)AGENTS[req & 3], AGENT_LENS[req & 3], false };
        fields[fcnt++] = { "content-type", 12, "application/json", 16, false };

        // Never-indexed authorization bearer token
        char* auth_ptr = &g_str_buf[sp];
        sp = write_ascii(&g_str_buf[0], sp, "Bearer tok_", 11);
        sp = write_u32_dec(&g_str_buf[0], sp, (uint)(r >> 16));
        fields[fcnt++] = { "authorization", 13, auth_ptr, (usz)(&g_str_buf[sp] - auth_ptr), true };

        // Custom trace header to exercise dynamic table FIFO eviction
        char* tr_ptr = &g_str_buf[sp];
        sp = write_ascii(&g_str_buf[0], sp, "trace-", 6);
        sp = write_u32_dec(&g_str_buf[0], sp, req * 1009 + (uint)(r & 0xFFF));
        fields[fcnt++] = { "x-request-id", 12, tr_ptr, (usz)(&g_str_buf[sp] - tr_ptr), false };

        usz wpos = 0;
        if (req == 20) {
            wpos += hpack::encode_size_update(&g_enc_dt, 1024, &g_wire[wpos], 16384 - wpos);
        } else if (req == 44) {
            wpos += hpack::encode_size_update(&g_enc_dt, 4096, &g_wire[wpos], 16384 - wpos);
        }

        bool use_huff = (req & 1) == 0;
        usz blen = hpack::encode_header_block(&g_enc_dt, &fields[0], fcnt, use_huff, &g_wire[wpos], 16384 - wpos);
        if (blen == hpack::INVALID_HPACK) return 0xDEAD0002;
        wpos += blen;
        h = fnv1a_bytes(h, &g_wire[0], wpos);

        hpack::HeaderField[16] dec_fields;
        usz dec_cnt = 0;
        if (!hpack::decode_header_block(&g_dec_dt, &g_trie, &g_wire[0], wpos, 4096, &dec_fields[0], 16, &dec_cnt, &g_arena[0], 32768)) {
            return 0xDEAD0003;
        }
        if (dec_cnt != fcnt) return 0xDEAD0004;

        for (usz i = 0; i < fcnt; i++) {
            if (!hpack_table::str_eq(dec_fields[i].name, dec_fields[i].name_len, fields[i].name, fields[i].name_len)) {
                return 0xDEAD0005;
            }
            if (!hpack_table::str_eq(dec_fields[i].val, dec_fields[i].val_len, fields[i].val, fields[i].val_len)) {
                return 0xDEAD0006;
            }
            if (dec_fields[i].never_index != fields[i].never_index) {
                return 0xDEAD0007;
            }
            h = fnv1a64(h, (ulong)CHECKERS[i & 1](&dec_fields[i]));
        }
        h = fnv1a64(h, (ulong)g_enc_dt.cur_size ^ ((ulong)g_enc_dt.evictions << 16));
    }
    if (g_enc_dt.cur_size != g_dec_dt.cur_size || g_enc_dt.evictions != g_dec_dt.evictions) {
        return 0xDEAD0008;
    }

    return h;
}
