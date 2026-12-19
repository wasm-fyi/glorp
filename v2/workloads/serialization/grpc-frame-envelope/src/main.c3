module main;

import base64;
import grpc;

fn ulong fnv1a64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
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

fn bool bytes_eq(char* a, char* b, usz n) @inline {
    for (usz i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

fn bool verify_grpc_spec_vectors() {
    // 1. -bin metadata Base64 unpadded test ("hello" -> "aGVsbG8")
    char[16] b64_enc;
    char[16] b64_dec;
    char[5] hello = "hello";
    usz elen = base64::encode(&hello[0], 5, &b64_enc[0], 16, false);
    if (elen != 7 || !bytes_eq(&b64_enc[0], "aGVsbG8", 7)) return false;
    usz dlen = base64::decode(&b64_enc[0], elen, &b64_dec[0], 16);
    if (dlen != 5 || !bytes_eq(&b64_dec[0], &hello[0], 5)) return false;

    // 2. grpc-message percent encoding ("bad\nmsg%1" -> "bad%0Amsg%251")
    char[32] pct_enc;
    char[32] pct_dec;
    char[9] raw_msg = { 'b','a','d','\n','m','s','g','%','1' };
    usz plen = grpc::percent_encode(&raw_msg[0], 9, &pct_enc[0], 32);
    if (plen != 13 || !bytes_eq(&pct_enc[0], "bad%0Amsg%251", 13)) return false;
    usz pdlen = grpc::percent_decode(&pct_enc[0], plen, &pct_dec[0], 32);
    if (pdlen != 9 || !bytes_eq(&pct_dec[0], &raw_msg[0], 9)) return false;

    // 3. grpc-timeout parsing and canonical normalization
    ulong ns1 = grpc::parse_timeout_ns("3600000u", 8);
    if (ns1 != 3_600_000_000) return false;
    char[16] tbuf;
    usz tlen = grpc::format_timeout_canonical(ns1, &tbuf[0], 16);
    // 3,600,000,000 ns == 3600 m? Wait: 3,600,000,000 / 1,000,000 = 3600m, or / 60s? Not exact M, exact 3600m!
    // Wait: 3_600_000_000 % 1_000_000_000 != 0, so 3600m.
    if (tlen != 5 || !bytes_eq(&tbuf[0], "3600m", 5)) return false;

    return true;
}

const usz STREAM_CAP = 65536;
char[STREAM_CAP] g_wire @align(16);
char[4096] g_msg @align(16);
char[4096] g_dec @align(16);
char[4096] g_scratch @align(16);

fn ulong benchmark() @export("benchmark") {
    if (!verify_grpc_spec_vectors()) return 0xDEAD0001;

    ulong h = 14695981039346656037;
    ulong rng = 0x6752504330303031;

    // Phase 1: Frame 40 mixed compressed & uncompressed gRPC protobuf envelopes into HTTP/2 DATA stream
    usz wire_len = 0;
    ulong[40] expected_msg_hashes;
    usz[40] expected_msg_lens;

    for (usz m = 0; m < 40; m++) {
        usz mlen = 128 + ((m * 73) % 1024);
        for (usz i = 0; i < mlen; i++) {
            if ((m & 1) == 0 && (i % 16) < 10) {
                g_msg[i] = (char)('A' + (m & 7));
            } else {
                g_msg[i] = (char)(splitmix64(&rng) & 0xFF);
            }
        }
        expected_msg_hashes[m] = base64::simd_checksum(&g_msg[0], mlen);
        expected_msg_lens[m] = mlen;

        bool do_comp = (m & 1) == 0;
        usz flen = grpc::encode_frame(
            &g_msg[0], mlen, do_comp,
            &g_wire[wire_len], STREAM_CAP - wire_len,
            &g_scratch[0], 4096
        );
        if (flen == 0) return 0xDEAD0002;
        wire_len += flen;
        h = fnv1a64(h, (ulong)flen);
    }

    // Phase 2: Deframe all 40 envelopes from the byte stream and verify payload integrity via SIMD128
    usz off = 0;
    for (usz m = 0; m < 40; m++) {
        usz dlen = 0;
        char flag = 0;
        if (!grpc::decode_next_frame(&g_wire[0], wire_len, &off, &g_dec[0], 4096, &dlen, &flag)) {
            return 0xDEAD0003;
        }
        if (dlen != expected_msg_lens[m]) return 0xDEAD0004;
        ulong dhash = base64::simd_checksum(&g_dec[0], dlen);
        if (dhash != expected_msg_hashes[m]) return 0xDEAD0005;
        h = fnv1a64(h, dhash ^ (ulong)flag);
    }
    if (off != wire_len) return 0xDEAD0006;

    // Phase 3: HTTP/2 metadata (-bin Base64, grpc-message percent-encoding, grpc-timeout normalization)
    char[256] meta_buf;
    char[256] meta_rt;
    for (usz k = 0; k < 64; k++) {
        // Binary trace token (-bin)
        char[48] bin_tok;
        for (usz j = 0; j < 48; j++) bin_tok[j] = (char)(splitmix64(&rng) & 0xFF);
        usz b64_len = base64::encode(&bin_tok[0], 48, &meta_buf[0], 256, (k & 1) != 0);
        usz dec_len = base64::decode(&meta_buf[0], b64_len, &meta_rt[0], 256);
        if (dec_len != 48 || !bytes_eq(&bin_tok[0], &meta_rt[0], 48)) return 0xDEAD0007;
        h = fnv1a64(h, base64::simd_checksum(&meta_buf[0], b64_len));

        // grpc-message percent encoding roundtrip
        char[64] err_msg;
        for (usz j = 0; j < 64; j++) {
            ulong r = splitmix64(&rng);
            err_msg[j] = (j % 7 == 0) ? (char)(r & 0x1F) :
                         (j % 11 == 0) ? '%' :
                         (char)(0x20 + (r % 95));
        }
        usz pe_len = grpc::percent_encode(&err_msg[0], 64, &meta_buf[0], 256);
        usz pd_len = grpc::percent_decode(&meta_buf[0], pe_len, &meta_rt[0], 256);
        if (pd_len != 64 || !bytes_eq(&err_msg[0], &meta_rt[0], 64)) return 0xDEAD0008;
        h = fnv1a64(h, (ulong)pe_len);

        // grpc-timeout parse + normalize
        const char[6] UNITS = { 'n', 'u', 'm', 'S', 'M', 'H' };
        ulong raw_num = 1000 + (splitmix64(&rng) % 5000000);
        char[16] t_in;
        char[16] t_norm;
        usz tn = 0;
        ulong tmp = raw_num;
        char[16] rev;
        usz rn = 0;
        while (tmp > 0) { rev[rn++] = (char)('0' + (tmp % 10)); tmp /= 10; }
        while (rn > 0) t_in[tn++] = rev[--rn];
        t_in[tn++] = UNITS[k % 4];
        ulong ns = grpc::parse_timeout_ns(&t_in[0], tn);
        if (ns == grpc::INVALID_U64) return 0xDEAD0009;
        usz norm_len = grpc::format_timeout_canonical(ns, &t_norm[0], 16);
        ulong ns_rt = grpc::parse_timeout_ns(&t_norm[0], norm_len);
        if (ns_rt != ns) return 0xDEAD000A;
        h = fnv1a64(h, ns_rt);
    }

    return h;
}
