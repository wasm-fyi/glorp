#include "minisign.hpp"
#include "monocypher.h"
#include "monocypher-ed25519.h"
#include <string.h>

namespace ms {

static const char B64_ALPHA[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static inline int b64_val(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

size_t base64_encode(const uint8_t *in, size_t in_len, char *out, size_t out_cap) {
    size_t pos = 0;
    for (size_t i = 0; i < in_len; i += 3) {
        if (pos + 4 >= out_cap) return 0;
        uint32_t b0 = in[i];
        uint32_t b1 = (i + 1 < in_len) ? in[i + 1] : 0;
        uint32_t b2 = (i + 2 < in_len) ? in[i + 2] : 0;
        uint32_t triple = (b0 << 16) | (b1 << 8) | b2;
        out[pos++] = B64_ALPHA[(triple >> 18) & 63];
        out[pos++] = B64_ALPHA[(triple >> 12) & 63];
        out[pos++] = (i + 1 < in_len) ? B64_ALPHA[(triple >> 6) & 63] : '=';
        out[pos++] = (i + 2 < in_len) ? B64_ALPHA[triple & 63] : '=';
    }
    if (pos < out_cap) out[pos] = '\0';
    return pos;
}

bool base64_decode(const char *in, size_t in_len, uint8_t *out, size_t *out_len, size_t out_cap) {
    if (in_len == 0 || (in_len % 4) != 0) return false;
    size_t pos = 0;
    for (size_t i = 0; i < in_len; i += 4) {
        char c0 = in[i], c1 = in[i + 1], c2 = in[i + 2], c3 = in[i + 3];
        int v0 = b64_val(c0);
        int v1 = b64_val(c1);
        if (v0 < 0 || v1 < 0) return false;

        bool pad2 = (c2 == '=');
        bool pad3 = (c3 == '=');
        if (pad2 && !pad3) return false;
        if ((pad2 || pad3) && (i + 4 != in_len)) return false;

        int v2 = pad2 ? 0 : b64_val(c2);
        int v3 = pad3 ? 0 : b64_val(c3);
        if (v2 < 0 || v3 < 0) return false;

        uint32_t triple = (static_cast<uint32_t>(v0) << 18) |
                          (static_cast<uint32_t>(v1) << 12) |
                          (static_cast<uint32_t>(v2) << 6) |
                          static_cast<uint32_t>(v3);

        if (pos >= out_cap) return false;
        out[pos++] = static_cast<uint8_t>((triple >> 16) & 0xff);
        if (!pad2) {
            if (pos >= out_cap) return false;
            out[pos++] = static_cast<uint8_t>((triple >> 8) & 0xff);
        }
        if (!pad3) {
            if (pos >= out_cap) return false;
            out[pos++] = static_cast<uint8_t>(triple & 0xff);
        }
    }
    *out_len = pos;
    return true;
}

static bool next_line(const char *text, size_t len, size_t &off, const char *&line, size_t &line_len) {
    if (off >= len) return false;
    size_t start = off;
    while (off < len && text[off] != '\n') {
        off++;
    }
    line_len = off - start;
    if (line_len > 0 && text[start + line_len - 1] == '\r') {
        line_len--;
    }
    line = text + start;
    if (off < len && text[off] == '\n') {
        off++;
    }
    return true;
}

bool parse_pubkey(const char *text, size_t len, PublicKey &out) {
    size_t off = 0;
    const char *l1 = nullptr, *l2 = nullptr;
    size_t l1_len = 0, l2_len = 0;
    if (!next_line(text, len, off, l1, l1_len)) return false;
    if (!next_line(text, len, off, l2, l2_len)) return false;
    if (l1_len < 18 || memcmp(l1, "untrusted comment:", 18) != 0) return false;

    uint8_t raw[42];
    size_t raw_len = 0;
    if (!base64_decode(l2, l2_len, raw, &raw_len, sizeof(raw)) || raw_len != 42) {
        return false;
    }
    if (raw[0] != 'E' || raw[1] != 'd') return false;
    memcpy(out.alg, raw, 2);
    memcpy(out.key_id, raw + 2, 8);
    memcpy(out.pk, raw + 10, 32);
    return true;
}

bool parse_sigfile(const char *text, size_t len, Signature &out) {
    size_t off = 0;
    const char *l1 = nullptr, *l2 = nullptr, *l3 = nullptr, *l4 = nullptr;
    size_t l1_len = 0, l2_len = 0, l3_len = 0, l4_len = 0;
    if (!next_line(text, len, off, l1, l1_len)) return false;
    if (!next_line(text, len, off, l2, l2_len)) return false;
    if (!next_line(text, len, off, l3, l3_len)) return false;
    if (!next_line(text, len, off, l4, l4_len)) return false;

    if (l1_len < 18 || memcmp(l1, "untrusted comment:", 18) != 0) return false;
    static const char TC_PREFIX[] = "trusted comment: ";
    constexpr size_t TC_PREFIX_LEN = 17;
    if (l3_len < TC_PREFIX_LEN || memcmp(l3, TC_PREFIX, TC_PREFIX_LEN) != 0) return false;

    uint8_t raw[74];
    size_t raw_len = 0;
    if (!base64_decode(l2, l2_len, raw, &raw_len, sizeof(raw)) || raw_len != 74) {
        return false;
    }
    if (raw[0] != 'E' || (raw[1] != 'd' && raw[1] != 'D')) return false;
    out.prehashed = (raw[1] == 'D');
    memcpy(out.alg, raw, 2);
    memcpy(out.key_id, raw + 2, 8);
    memcpy(out.sig, raw + 10, 64);

    size_t tc_len = l3_len - TC_PREFIX_LEN;
    if (tc_len >= sizeof(out.trusted_comment)) return false;
    memcpy(out.trusted_comment, l3 + TC_PREFIX_LEN, tc_len);
    out.trusted_comment[tc_len] = '\0';
    out.trusted_comment_len = tc_len;

    size_t g_len = 0;
    if (!base64_decode(l4, l4_len, out.global_sig, &g_len, 64) || g_len != 64) {
        return false;
    }
    return true;
}

static size_t append_str(char *out, size_t pos, size_t cap, const char *s, size_t n) {
    if (pos + n >= cap) return pos;
    memcpy(out + pos, s, n);
    return pos + n;
}

size_t format_pubkey(const PublicKey &pk, const char *comment, char *out, size_t out_cap) {
    uint8_t raw[42];
    memcpy(raw, pk.alg, 2);
    memcpy(raw + 2, pk.key_id, 8);
    memcpy(raw + 10, pk.pk, 32);

    size_t pos = 0;
    pos = append_str(out, pos, out_cap, "untrusted comment: ", 19);
    pos = append_str(out, pos, out_cap, comment, strlen(comment));
    pos = append_str(out, pos, out_cap, "\n", 1);
    pos += base64_encode(raw, 42, out + pos, out_cap - pos);
    pos = append_str(out, pos, out_cap, "\n", 1);
    if (pos < out_cap) out[pos] = '\0';
    return pos;
}

size_t format_sigfile(const Signature &sig, const char *untrusted, char *out, size_t out_cap) {
    uint8_t raw[74];
    memcpy(raw, sig.alg, 2);
    memcpy(raw + 2, sig.key_id, 8);
    memcpy(raw + 10, sig.sig, 64);

    size_t pos = 0;
    pos = append_str(out, pos, out_cap, "untrusted comment: ", 19);
    pos = append_str(out, pos, out_cap, untrusted, strlen(untrusted));
    pos = append_str(out, pos, out_cap, "\n", 1);
    pos += base64_encode(raw, 74, out + pos, out_cap - pos);
    pos = append_str(out, pos, out_cap, "\ntrusted comment: ", 18);
    pos = append_str(out, pos, out_cap, sig.trusted_comment, sig.trusted_comment_len);
    pos = append_str(out, pos, out_cap, "\n", 1);
    pos += base64_encode(sig.global_sig, 64, out + pos, out_cap - pos);
    pos = append_str(out, pos, out_cap, "\n", 1);
    if (pos < out_cap) out[pos] = '\0';
    return pos;
}

} // namespace ms

extern "C" {

int32_t c_verify_parse(ms::VerifyContext *ctx) {
    if (!ctx || !ctx->pubkey_text || !ctx->sigfile_text) return -1;
    if (!ms::parse_pubkey(ctx->pubkey_text, ctx->pubkey_len, ctx->parsed_pk)) return -2;
    if (!ms::parse_sigfile(ctx->sigfile_text, ctx->sigfile_len, ctx->parsed_sig)) return -3;
    ctx->parsed_ok = 1;
    return 0;
}

int32_t c_check_key_id(ms::VerifyContext *ctx) {
    if (memcmp(ctx->parsed_pk.key_id, ctx->parsed_sig.key_id, 8) != 0) {
        return -1;
    }
    return 0;
}

int64_t c_get_key_id(ms::VerifyContext *ctx, int32_t which) {
    uint64_t v = 0;
    const uint8_t *p = (which == 0) ? ctx->parsed_pk.key_id : ctx->parsed_sig.key_id;
    memcpy(&v, p, 8);
    return static_cast<int64_t>(v);
}

int32_t c_verify_primary_sig(ms::VerifyContext *ctx) {
    if (ctx->parsed_sig.prehashed) {
        crypto_blake2b(ctx->scratch_digest, 64, ctx->message, ctx->message_len);
        int rc = crypto_ed25519_check(
            ctx->parsed_sig.sig, ctx->parsed_pk.pk, ctx->scratch_digest, 64
        );
        return rc;
    }
    return crypto_ed25519_check(
        ctx->parsed_sig.sig, ctx->parsed_pk.pk, ctx->message, ctx->message_len
    );
}

int32_t c_verify_global_sig(ms::VerifyContext *ctx) {
    uint8_t global_msg[320];
    size_t tc_len = ctx->parsed_sig.trusted_comment_len;
    if (tc_len > 255) return -1;
    memcpy(global_msg, ctx->parsed_sig.sig, 64);
    memcpy(global_msg + 64, ctx->parsed_sig.trusted_comment, tc_len);
    return crypto_ed25519_check(
        ctx->parsed_sig.global_sig, ctx->parsed_pk.pk, global_msg, 64 + tc_len
    );
}

void c_zeroize_ctx(ms::VerifyContext *ctx) {
    if (!ctx) return;
    crypto_wipe(ctx->scratch_digest, sizeof(ctx->scratch_digest));
    crypto_wipe(&ctx->parsed_sig, sizeof(ctx->parsed_sig));
    ctx->parsed_ok = 0;
}

} // extern "C"
