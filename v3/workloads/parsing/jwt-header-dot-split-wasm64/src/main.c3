module main;

import jwt;

const char[64] B64URL_ALPH = {
    'A','B','C','D','E','F','G','H','I','J','K','L','M','N','O','P',
    'Q','R','S','T','U','V','W','X','Y','Z','a','b','c','d','e','f',
    'g','h','i','j','k','l','m','n','o','p','q','r','s','t','u','v',
    'w','x','y','z','0','1','2','3','4','5','6','7','8','9','-','_',
};

char[2048] g_tok_buf @align(16);

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) @inline {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn uint encode_b64url(char* src, uint len, char* dst) {
    uint out = 0;
    uint i = 0;
    while (i + 3 <= len) {
        uint v = ((uint)src[i] << 16) | ((uint)src[i + 1] << 8) | (uint)src[i + 2];
        dst[out++] = B64URL_ALPH[(v >> 18) & 63];
        dst[out++] = B64URL_ALPH[(v >> 12) & 63];
        dst[out++] = B64URL_ALPH[(v >> 6) & 63];
        dst[out++] = B64URL_ALPH[v & 63];
        i += 3;
    }
    uint rem = len - i;
    if (rem == 1) {
        uint v = (uint)src[i];
        dst[out++] = B64URL_ALPH[(v >> 2) & 63];
        dst[out++] = B64URL_ALPH[(v & 3) << 4];
    } else if (rem == 2) {
        uint v = ((uint)src[i] << 8) | (uint)src[i + 1];
        dst[out++] = B64URL_ALPH[(v >> 10) & 63];
        dst[out++] = B64URL_ALPH[(v >> 4) & 63];
        dst[out++] = B64URL_ALPH[(v & 15) << 2];
    }
    return out;
}

fn uint build_synth_jwt(ulong* rng, uint idx, char* dst) {
    char* hdr = "{\"alg\":\"HS256\",\"typ\":\"JWT\"}";
    uint hlen = 27;
    if ((idx & 3) == 1) { hdr = "{\"alg\":\"RS256\",\"typ\":\"JWT\"}"; }
    else if ((idx & 3) == 2) { hdr = "{\"alg\":\"ES256\",\"typ\":\"JWT\"}"; }
    else if ((idx & 3) == 3) { hdr = "{\"alg\":\"EdDSA\",\"typ\":\"JWT\"}"; }

    uint pos = encode_b64url(hdr, hlen, dst);
    dst[pos++] = '.';

    uint pay_raw_len = 48 + (uint)(splitmix64(rng) & 127);
    char[192] pay_raw;
    for (uint k = 0; k < pay_raw_len; k++) {
        pay_raw[k] = (char)('a' + (uint)(splitmix64(rng) % 26));
    }
    pos += encode_b64url(&pay_raw[0], pay_raw_len, dst + pos);
    dst[pos++] = '.';

    uint sig_len = 43 + (idx & 31);
    if ((sig_len & 3) == 1) sig_len++;
    for (uint k = 0; k < sig_len; k++) {
        dst[pos++] = B64URL_ALPH[(uint)(splitmix64(rng) & 63)];
    }

    // Inject deterministic malformed tokens on every 16th iteration to verify error paths
    if ((idx & 15) == 13) {
        dst[pos - 1] = '='; // forbidden padding
    } else if ((idx & 15) == 14) {
        dst[pos / 2] = '.'; // extra dot
    } else if ((idx & 15) == 15) {
        pos = 12; // no dots
    }
    return pos;
}

fn ulong benchmark() @export("benchmark") {
    ulong rng = 0x4A57545F53494D44;
    ulong h = 14695981039346656037;

    // Canonical RFC 7519 Appendix A.1 + adversarial tokens
    char* fixed_0 = "eyJ0eXAiOiJKV1QiLA0KICJhbGciOiJIUzI1NiJ9.eyJpc3MiOiJqb2UiLA0KICJleHAiOjEzMDA4MTkzODAsDQogImh0dHA6Ly9leGFtcGxlLmNvbS9pc19yb290Ijp0cnVlfQ.dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
    char* fixed_1 = "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkFsaWNlIn0.abc_def-123";
    char* fixed_2 = "eyJhbGciOiJub25lIn0.eyJhIjoxfQ."; // unsecured JWS with empty sig
    char* fixed_3 = "eyJhbGciOiJIUzI1NiJ9.bad+char.sig"; // invalid '+'
    char* fixed_4 = "eyJhbGciOiJIUzI1NiJ9.a.b.c"; // too many dots

    char*[5] fixed_toks = { fixed_0, fixed_1, fixed_2, fixed_3, fixed_4 };
    for (uint pass = 0; pass < 16; pass++) {
        for (uint ti = 0; ti < 5; ti++) {
            char* s = fixed_toks[ti];
            uint slen = 0;
            while (s[slen] != 0) {
                g_tok_buf[slen] = s[slen];
                slen++;
            }
            jwt::JwtResult r = jwt::parse_jwt(&g_tok_buf[0], slen);
            h = fnv1a_u64(h, (ulong)r.status | ((ulong)r.header.len << 8) | ((ulong)r.payload.len << 24) | ((ulong)r.alg_tag << 32));
        }

        for (uint i = 0; i < 64; i++) {
            uint tlen = build_synth_jwt(&rng, i, &g_tok_buf[0]);
            jwt::JwtResult r = jwt::parse_jwt(&g_tok_buf[0], tlen);
            h = fnv1a_u64(h, (ulong)r.status | ((ulong)r.header.len << 8) | ((ulong)r.payload.len << 24) | ((ulong)r.signature.len << 40));
            h = fnv1a_u64(h, (ulong)r.alg_tag ^ (ulong)r.simd_chunks);
        }
    }
    return h;
}
