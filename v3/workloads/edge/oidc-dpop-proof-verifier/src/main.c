#include "dpop.h"
#include "yyjson.h"
#include "monocypher-ed25519.h"
#include "picohttpparser.h"
#include <stdio.h>
#include <string.h>

enum {
    DPOP_OK = 0,
    DPOP_ERR_MALFORMED = 1,
    DPOP_ERR_REPLAY = 2,
    DPOP_ERR_BINDING = 3,
    DPOP_ERR_ATH = 4,
    DPOP_ERR_IAT = 5,
    DPOP_ERR_SIG = 6,
};

static const char B64U[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

static size_t b64u_encode(const uint8_t *in, size_t len, char *out) {
    size_t j = 0;
    size_t i = 0;
    while (i + 3u <= len) {
        uint32_t v = ((uint32_t)in[i] << 16) | ((uint32_t)in[i + 1] << 8) | in[i + 2];
        out[j++] = B64U[(v >> 18) & 63u];
        out[j++] = B64U[(v >> 12) & 63u];
        out[j++] = B64U[(v >> 6) & 63u];
        out[j++] = B64U[v & 63u];
        i += 3u;
    }
    size_t rem = len - i;
    if (rem == 1u) {
        uint32_t b0 = in[i];
        out[j++] = B64U[(b0 >> 2) & 63u];
        out[j++] = B64U[(b0 << 4) & 63u];
    } else if (rem == 2u) {
        uint32_t v = ((uint32_t)in[i] << 8) | in[i + 1];
        out[j++] = B64U[(v >> 10) & 63u];
        out[j++] = B64U[(v >> 4) & 63u];
        out[j++] = B64U[(v << 2) & 63u];
    }
    out[j] = '\0';
    return j;
}

static int b64u_val(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '-') return 62;
    if (c == '_') return 63;
    return -1;
}

static int b64u_decode(const char *in, size_t len, uint8_t *out, size_t max_out, size_t *out_len) {
    size_t rem = len & 3u;
    if (len == 0u || rem == 1u) return -1;
    size_t j = 0;
    size_t i = 0;
    while (i + 4u <= len) {
        int a = b64u_val(in[i]), b = b64u_val(in[i + 1]);
        int c = b64u_val(in[i + 2]), d = b64u_val(in[i + 3]);
        if (a < 0 || b < 0 || c < 0 || d < 0) return -1;
        if (j + 3u > max_out) return -1;
        uint32_t v = ((uint32_t)a << 18) | ((uint32_t)b << 12) | ((uint32_t)c << 6) | (uint32_t)d;
        out[j++] = (uint8_t)(v >> 16);
        out[j++] = (uint8_t)(v >> 8);
        out[j++] = (uint8_t)v;
        i += 4u;
    }
    if (rem == 2u) {
        int a = b64u_val(in[i]), b = b64u_val(in[i + 1]);
        if (a < 0 || b < 0 || j + 1u > max_out) return -1;
        uint32_t v = ((uint32_t)a << 6) | (uint32_t)b;
        out[j++] = (uint8_t)(v >> 4);
    } else if (rem == 3u) {
        int a = b64u_val(in[i]), b = b64u_val(in[i + 1]), c = b64u_val(in[i + 2]);
        if (a < 0 || b < 0 || c < 0 || j + 2u > max_out) return -1;
        uint32_t v = ((uint32_t)a << 12) | ((uint32_t)b << 6) | (uint32_t)c;
        out[j++] = (uint8_t)(v >> 10);
        out[j++] = (uint8_t)(v >> 2);
    }
    *out_len = j;
    return 0;
}

// JTI replay cache: 512-bit Bloom filter + 256-slot open-addressing hash table
#define JTI_SLOTS 256u
typedef struct {
    uint64_t bloom[8];
    uint64_t hashes[JTI_SLOTS];
    uint64_t exp_ts[JTI_SLOTS];
    uint8_t occupied[JTI_SLOTS];
} JtiReplayCache;

static inline uint64_t hash_str_64(const char *s, size_t n) {
    return glorp_fnv1a64_bytes(14695981039346656037ULL, s, n);
}

static bool jti_check_and_insert(JtiReplayCache *c, const char *jti, size_t jti_len, uint64_t now) {
    uint64_t h1 = hash_str_64(jti, jti_len);
    uint64_t h2 = glorp_fnv1a64_u64(h1 ^ 0x9e3779b97f4a7c15ULL, (uint64_t)jti_len);
    uint32_t b1 = (uint32_t)(h1 & 511u);
    uint32_t b2 = (uint32_t)(h2 & 511u);
    bool maybe_present = ((c->bloom[b1 >> 6] >> (b1 & 63u)) & 1ULL) &&
                         ((c->bloom[b2 >> 6] >> (b2 & 63u)) & 1ULL);

    uint32_t slot = (uint32_t)(h1 & (JTI_SLOTS - 1u));
    if (maybe_present) {
        for (uint32_t p = 0; p < JTI_SLOTS; p++) {
            uint32_t idx = (slot + p) & (JTI_SLOTS - 1u);
            if (!c->occupied[idx]) break;
            if (c->hashes[idx] == h1 && c->exp_ts[idx] >= now) {
                return false; // Replay detected!
            }
        }
    }
    c->bloom[b1 >> 6] |= (1ULL << (b1 & 63u));
    c->bloom[b2 >> 6] |= (1ULL << (b2 & 63u));
    for (uint32_t p = 0; p < JTI_SLOTS; p++) {
        uint32_t idx = (slot + p) & (JTI_SLOTS - 1u);
        if (!c->occupied[idx] || c->exp_ts[idx] < now) {
            c->occupied[idx] = 1u;
            c->hashes[idx] = h1;
            c->exp_ts[idx] = now + 300ULL;
            break;
        }
    }
    return true;
}

// RFC 9449 canonical HTU normalizer: lowercase scheme & host, strip default port (:443/:80), strip query & fragment
static size_t normalize_htu(const char *raw, size_t len, char *out, size_t max_out) {
    size_t i = 0, j = 0;
    // Lowercase scheme up to "://"
    while (i < len && raw[i] != ':' && j + 1 < max_out) {
        char c = raw[i++];
        out[j++] = (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;
    }
    if (i + 3 > len || raw[i] != ':' || raw[i + 1] != '/' || raw[i + 2] != '/') {
        out[j] = '\0';
        return 0;
    }
    bool is_https = (j == 5 && memcmp(out, "https", 5) == 0);
    bool is_http = (j == 4 && memcmp(out, "http", 4) == 0);
    out[j++] = ':'; out[j++] = '/'; out[j++] = '/';
    i += 3;

    // Lowercase host and inspect optional port
    size_t host_start = i;
    size_t colon_pos = (size_t)-1;
    while (i < len && raw[i] != '/' && raw[i] != '?' && raw[i] != '#') {
        if (raw[i] == ':') colon_pos = i;
        i++;
    }
    size_t host_end = i;
    if (colon_pos != (size_t)-1) {
        size_t port_len = host_end - (colon_pos + 1);
        const char *port_s = raw + colon_pos + 1;
        if ((is_https && port_len == 3 && memcmp(port_s, "443", 3) == 0) ||
            (is_http && port_len == 2 && memcmp(port_s, "80", 2) == 0)) {
            host_end = colon_pos;
        }
    }
    for (size_t k = host_start; k < host_end && j + 1 < max_out; k++) {
        char c = raw[k];
        out[j++] = (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;
    }
    // Path up to '?' or '#' (preserve case; default to '/' if empty)
    if (i >= len || raw[i] == '?' || raw[i] == '#') {
        if (j + 1 < max_out) out[j++] = '/';
    } else {
        while (i < len && raw[i] != '?' && raw[i] != '#' && j + 1 < max_out) {
            out[j++] = raw[i++];
        }
    }
    out[j] = '\0';
    return j;
}

static bool eq_ci_n(const char *a, size_t alen, const char *b) {
    size_t blen = strlen(b);
    if (alen != blen) return false;
    for (size_t i = 0; i < alen; i++) {
        char ca = (a[i] >= 'A' && a[i] <= 'Z') ? (char)(a[i] + 32) : a[i];
        char cb = (b[i] >= 'A' && b[i] <= 'Z') ? (char)(b[i] + 32) : b[i];
        if (ca != cb) return false;
    }
    return true;
}

static int32_t verify_dpop_http_request(
    const char *http_req,
    size_t req_len,
    uint64_t now_ts,
    JtiReplayCache *replay_cache,
    uint64_t *out_jkt_hash
) {
    const char *method = NULL, *path = NULL;
    size_t method_len = 0, path_len = 0;
    int minor_ver = 0;
    struct phr_header headers[16];
    size_t num_headers = 16;

    int parsed = phr_parse_request(
        http_req, req_len, &method, &method_len, &path, &path_len,
        &minor_ver, headers, &num_headers, 0);
    if (parsed < 0) return dpop_guard_check(DPOP_ERR_MALFORMED);

    const char *host = NULL, *auth = NULL, *dpop_hdr = NULL;
    size_t host_len = 0, auth_len = 0, dpop_len = 0;
    for (size_t i = 0; i < num_headers; i++) {
        if (eq_ci_n(headers[i].name, headers[i].name_len, "Host")) {
            host = headers[i].value; host_len = headers[i].value_len;
        } else if (eq_ci_n(headers[i].name, headers[i].name_len, "Authorization")) {
            auth = headers[i].value; auth_len = headers[i].value_len;
        } else if (eq_ci_n(headers[i].name, headers[i].name_len, "DPoP")) {
            dpop_hdr = headers[i].value; dpop_len = headers[i].value_len;
        }
    }
    if (!host || !auth || !dpop_hdr || auth_len < 6 || memcmp(auth, "DPoP ", 5) != 0) {
        return dpop_guard_check(DPOP_ERR_MALFORMED);
    }
    const char *access_tok = auth + 5;
    size_t access_tok_len = auth_len - 5;

    // Split JWT header.payload.sig
    const char *dot1 = (const char *)memchr(dpop_hdr, '.', dpop_len);
    if (!dot1) return dpop_guard_check(DPOP_ERR_MALFORMED);
    size_t h_len = (size_t)(dot1 - dpop_hdr);
    const char *p_start = dot1 + 1;
    size_t rem_len = dpop_len - h_len - 1;
    const char *dot2 = (const char *)memchr(p_start, '.', rem_len);
    if (!dot2) return dpop_guard_check(DPOP_ERR_MALFORMED);
    size_t p_len = (size_t)(dot2 - p_start);
    const char *s_start = dot2 + 1;
    size_t s_len = dpop_len - (h_len + 1 + p_len + 1);

    uint8_t hdr_json[512], pay_json[512], sig_bytes[64];
    size_t hdr_json_len = 0, pay_json_len = 0, sig_bytes_len = 0;
    if (b64u_decode(dpop_hdr, h_len, hdr_json, sizeof(hdr_json) - 1, &hdr_json_len) != 0 ||
        b64u_decode(p_start, p_len, pay_json, sizeof(pay_json) - 1, &pay_json_len) != 0 ||
        b64u_decode(s_start, s_len, sig_bytes, sizeof(sig_bytes), &sig_bytes_len) != 0 ||
        sig_bytes_len != 64u) {
        return dpop_guard_check(DPOP_ERR_MALFORMED);
    }
    hdr_json[hdr_json_len] = '\0';
    pay_json[pay_json_len] = '\0';

    yyjson_doc *hdoc = yyjson_read((const char *)hdr_json, hdr_json_len, 0);
    yyjson_doc *pdoc = yyjson_read((const char *)pay_json, pay_json_len, 0);
    if (!hdoc || !pdoc) {
        if (hdoc) yyjson_doc_free(hdoc);
        if (pdoc) yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_MALFORMED);
    }

    yyjson_val *hroot = yyjson_doc_get_root(hdoc);
    yyjson_val *proot = yyjson_doc_get_root(pdoc);
    const char *typ = yyjson_get_str(yyjson_obj_get(hroot, "typ"));
    const char *alg = yyjson_get_str(yyjson_obj_get(hroot, "alg"));
    yyjson_val *jwk = yyjson_obj_get(hroot, "jwk");
    const char *kty = yyjson_get_str(yyjson_obj_get(jwk, "kty"));
    const char *crv = yyjson_get_str(yyjson_obj_get(jwk, "crv"));
    const char *x_b64 = yyjson_get_str(yyjson_obj_get(jwk, "x"));

    if (!typ || strcmp(typ, "dpop+jwt") != 0 || !alg || strcmp(alg, "EdDSA") != 0 ||
        !kty || strcmp(kty, "OKP") != 0 || !crv || strcmp(crv, "Ed25519") != 0 || !x_b64) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_MALFORMED);
    }

    uint8_t pubkey[32];
    size_t pubkey_len = 0;
    if (b64u_decode(x_b64, strlen(x_b64), pubkey, sizeof(pubkey), &pubkey_len) != 0 || pubkey_len != 32u) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_MALFORMED);
    }

    // Verify Ed25519 signature over `header_b64.payload_b64`
    size_t signed_len = h_len + 1u + p_len;
    if (crypto_ed25519_check(sig_bytes, pubkey, (const uint8_t *)dpop_hdr, signed_len) != 0) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_SIG);
    }

    // Validate claims: iat freshness (+/- 60s), jti replay, htm, normalized htu, ath
    yyjson_val *iat_v = yyjson_obj_get(proot, "iat");
    const char *jti = yyjson_get_str(yyjson_obj_get(proot, "jti"));
    const char *htm = yyjson_get_str(yyjson_obj_get(proot, "htm"));
    const char *htu = yyjson_get_str(yyjson_obj_get(proot, "htu"));
    const char *ath = yyjson_get_str(yyjson_obj_get(proot, "ath"));
    if (!iat_v || !yyjson_is_int(iat_v) || !jti || !htm || !htu || !ath) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_MALFORMED);
    }

    uint64_t iat = yyjson_get_uint(iat_v);
    if (iat + 60ULL < now_ts || iat > now_ts + 60ULL) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_IAT);
    }

    if (!jti_check_and_insert(replay_cache, jti, strlen(jti), now_ts)) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_REPLAY);
    }

    // Build canonical request HTU: "https://" + host + path
    char raw_req_uri[256], norm_req_uri[256], norm_claim_uri[256];
    size_t rpos = 0;
    memcpy(raw_req_uri, "https://", 8);
    rpos = 8;
    if (rpos + host_len + path_len + 1 >= sizeof(raw_req_uri)) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_MALFORMED);
    }
    memcpy(raw_req_uri + rpos, host, host_len);
    rpos += host_len;
    memcpy(raw_req_uri + rpos, path, path_len);
    rpos += path_len;
    raw_req_uri[rpos] = '\0';

    size_t n1 = normalize_htu(raw_req_uri, rpos, norm_req_uri, sizeof(norm_req_uri));
    size_t n2 = normalize_htu(htu, strlen(htu), norm_claim_uri, sizeof(norm_claim_uri));
    if (!eq_ci_n(htm, strlen(htm), method) && !(strlen(htm) == method_len && memcmp(htm, method, method_len) == 0)) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_BINDING);
    }
    // Enforce exact case-sensitive HTTP method and normalized HTU match
    if (strlen(htm) != method_len || memcmp(htm, method, method_len) != 0 ||
        n1 == 0 || n1 != n2 || memcmp(norm_req_uri, norm_claim_uri, n1) != 0) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_BINDING);
    }

    // Verify RFC 9449 `ath` = base64url(SHA-256(access_token))
    uint8_t tok_sha[32];
    char expected_ath[64];
    sha256_hash((const uint8_t *)access_tok, access_tok_len, tok_sha);
    size_t ath_len = b64u_encode(tok_sha, 32u, expected_ath);
    if (strlen(ath) != ath_len || memcmp(ath, expected_ath, ath_len) != 0) {
        yyjson_doc_free(hdoc);
        yyjson_doc_free(pdoc);
        return dpop_guard_check(DPOP_ERR_ATH);
    }

    // RFC 7638 JWK thumbprint digest for binding verification
    *out_jkt_hash = glorp_fnv1a64_bytes(14695981039346656037ULL, pubkey, 32u);
    yyjson_doc_free(hdoc);
    yyjson_doc_free(pdoc);
    return dpop_guard_check(DPOP_OK);
}

static size_t build_signed_dpop_request(
    char *out_buf,
    size_t max_len,
    const char *method,
    const char *req_path,
    const char *host_hdr,
    const char *claim_htm,
    const char *claim_htu,
    const char *jti,
    uint64_t iat,
    const char *access_tok,
    const char *ath_override,
    const uint8_t secret_key[64],
    const uint8_t public_key[32],
    bool corrupt_sig
) {
    char pub_b64[64];
    b64u_encode(public_key, 32u, pub_b64);

    char hdr_json[256];
    int hn = snprintf(
        hdr_json, sizeof(hdr_json),
        "{\"typ\":\"dpop+jwt\",\"alg\":\"EdDSA\",\"jwk\":{\"kty\":\"OKP\",\"crv\":\"Ed25519\",\"x\":\"%s\"}}",
        pub_b64);

    char ath_b64[64];
    if (ath_override) {
        snprintf(ath_b64, sizeof(ath_b64), "%s", ath_override);
    } else {
        uint8_t sha[32];
        sha256_hash((const uint8_t *)access_tok, strlen(access_tok), sha);
        b64u_encode(sha, 32u, ath_b64);
    }

    char pay_json[384];
    int pn = snprintf(
        pay_json, sizeof(pay_json),
        "{\"jti\":\"%s\",\"htm\":\"%s\",\"htu\":\"%s\",\"iat\":%llu,\"ath\":\"%s\"}",
        jti, claim_htm, claim_htu, (unsigned long long)iat, ath_b64);

    char jwt[1024];
    size_t p1 = b64u_encode((const uint8_t *)hdr_json, (size_t)hn, jwt);
    jwt[p1++] = '.';
    size_t p2 = b64u_encode((const uint8_t *)pay_json, (size_t)pn, jwt + p1);
    size_t signed_len = p1 + p2;

    uint8_t sig[64];
    crypto_ed25519_sign(sig, secret_key, (const uint8_t *)jwt, signed_len);
    if (corrupt_sig) sig[0] ^= 0xffu;

    jwt[signed_len++] = '.';
    size_t p3 = b64u_encode(sig, 64u, jwt + signed_len);
    jwt[signed_len + p3] = '\0';

    int total = snprintf(
        out_buf, max_len,
        "%s %s HTTP/1.1\r\nHost: %s\r\nAuthorization: DPoP %s\r\nDPoP: %s\r\n\r\n",
        method, req_path, host_hdr, access_tok, jwt);
    return (size_t)total;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t seed[32];
    for (int i = 0; i < 32; i++) seed[i] = (uint8_t)(0x41 + i);
    uint8_t sk[64], pk[32];
    crypto_ed25519_key_pair(sk, pk, seed);

    JtiReplayCache cache;
    memset(&cache, 0, sizeof(cache));

    uint64_t acc = glorp_fnv1a64_init();
    uint32_t ok_cnt = 0, replay_cnt = 0, bind_cnt = 0, ath_cnt = 0, iat_cnt = 0, sig_cnt = 0;
    const uint64_t now = 1734560000ULL;

    char req[1536];
    for (uint32_t i = 0; i < 36u; i++) {
        char jti[32], tok[64];
        snprintf(jti, sizeof(jti), "jti-edge-%04u", i);
        snprintf(tok, sizeof(tok), "at_live_v3_%04u_secret_bearer", i);

        // Mix valid requests (with host/port/query canonicalization) and RFC 9449 attack cases
        const char *method = "POST";
        const char *path = "/oauth/v2/userinfo?scope=openid#frag";
        const char *host = "API.EXAMPLE.COM:443";
        const char *claim_htm = "POST";
        const char *claim_htu = "https://api.example.com/oauth/v2/userinfo";
        uint64_t iat = now - (i % 15u);
        const char *ath_ov = NULL;
        bool bad_sig = false;

        if (i % 9u == 3u) {
            // Replay same JTI as previous request
            snprintf(jti, sizeof(jti), "jti-edge-%04u", i - 1u);
        } else if (i % 9u == 4u) {
            claim_htm = "GET"; // HTTP method binding mismatch
        } else if (i % 9u == 5u) {
            ath_ov = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"; // wrong ath
        } else if (i % 9u == 6u) {
            iat = now - 180ULL; // expired proof
        } else if (i % 9u == 7u) {
            bad_sig = true; // forged Ed25519 signature
        }

        size_t rlen = build_signed_dpop_request(
            req, sizeof(req), method, path, host, claim_htm, claim_htu,
            jti, iat, tok, ath_ov, sk, pk, bad_sig);

        uint64_t jkt = 0;
        int32_t rc = verify_dpop_http_request(req, rlen, now, &cache, &jkt);
        switch (rc) {
            case DPOP_OK: ok_cnt++; acc = glorp_fnv1a64_u64(acc, jkt ^ i); break;
            case DPOP_ERR_REPLAY: replay_cnt++; break;
            case DPOP_ERR_BINDING: bind_cnt++; break;
            case DPOP_ERR_ATH: ath_cnt++; break;
            case DPOP_ERR_IAT: iat_cnt++; break;
            case DPOP_ERR_SIG: sig_cnt++; break;
            default: __builtin_trap();
        }
        acc = glorp_fnv1a64_u64(acc, (uint64_t)rc);
    }

    if (ok_cnt != 16u || replay_cnt != 4u || bind_cnt != 4u ||
        ath_cnt != 4u || iat_cnt != 4u || sig_cnt != 4u) {
        __builtin_trap();
    }

    acc = glorp_fnv1a64_u64(acc, ok_cnt);
    acc = glorp_fnv1a64_u64(acc, replay_cnt);
    acc = glorp_fnv1a64_u64(acc, bind_cnt);
    acc = glorp_fnv1a64_u64(acc, ath_cnt);
    acc = glorp_fnv1a64_u64(acc, iat_cnt);
    acc = glorp_fnv1a64_u64(acc, sig_cnt);
    return acc;
}
