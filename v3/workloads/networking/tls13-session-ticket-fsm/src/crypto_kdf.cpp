#include "tls13.hpp"

namespace tls13 {

static const uint32_t SHA256_K[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u, 0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u, 0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu, 0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u, 0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u, 0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u, 0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u, 0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u, 0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

static inline uint32_t rotr32(uint32_t x, uint32_t n) { return (x >> n) | (x << (32u - n)); }

static void sha256_transform(Sha256Ctx *ctx, const uint8_t blk[64]) {
    uint32_t w[64];
    for (uint32_t i = 0; i < 16; i++) {
        w[i] = (uint32_t(blk[i * 4]) << 24) | (uint32_t(blk[i * 4 + 1]) << 16) |
               (uint32_t(blk[i * 4 + 2]) << 8) | uint32_t(blk[i * 4 + 3]);
    }
    for (uint32_t i = 16; i < 64; i++) {
        uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    uint32_t a = ctx->state[0], b = ctx->state[1], c = ctx->state[2], d = ctx->state[3];
    uint32_t e = ctx->state[4], f = ctx->state[5], g = ctx->state[6], h = ctx->state[7];
    for (uint32_t i = 0; i < 64; i++) {
        uint32_t S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + SHA256_K[i] + w[i];
        uint32_t S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    ctx->state[0] += a; ctx->state[1] += b; ctx->state[2] += c; ctx->state[3] += d;
    ctx->state[4] += e; ctx->state[5] += f; ctx->state[6] += g; ctx->state[7] += h;
}

void sha256_init(Sha256Ctx *ctx) {
    ctx->state[0] = 0x6a09e667u; ctx->state[1] = 0xbb67ae85u;
    ctx->state[2] = 0x3c6ef372u; ctx->state[3] = 0xa54ff53au;
    ctx->state[4] = 0x510e527fu; ctx->state[5] = 0x9b05688cu;
    ctx->state[6] = 0x1f83d9abu; ctx->state[7] = 0x5be0cd19u;
    ctx->bitlen = 0;
    ctx->buf_len = 0;
}

void sha256_update(Sha256Ctx *ctx, const uint8_t *data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        ctx->buf[ctx->buf_len++] = data[i];
        if (ctx->buf_len == 64) {
            sha256_transform(ctx, ctx->buf);
            ctx->bitlen += 512;
            ctx->buf_len = 0;
        }
    }
}

void sha256_final(Sha256Ctx *ctx, uint8_t out[32]) {
    uint32_t i = ctx->buf_len;
    if (ctx->buf_len < 56) {
        ctx->buf[i++] = 0x80;
        while (i < 56) ctx->buf[i++] = 0x00;
    } else {
        ctx->buf[i++] = 0x80;
        while (i < 64) ctx->buf[i++] = 0x00;
        sha256_transform(ctx, ctx->buf);
        memset(ctx->buf, 0, 56);
    }
    ctx->bitlen += uint64_t(ctx->buf_len) * 8u;
    for (int k = 0; k < 8; k++) {
        ctx->buf[56 + k] = uint8_t(ctx->bitlen >> ((7 - k) * 8));
    }
    sha256_transform(ctx, ctx->buf);
    for (uint32_t j = 0; j < 8; j++) {
        out[j * 4 + 0] = uint8_t(ctx->state[j] >> 24);
        out[j * 4 + 1] = uint8_t(ctx->state[j] >> 16);
        out[j * 4 + 2] = uint8_t(ctx->state[j] >> 8);
        out[j * 4 + 3] = uint8_t(ctx->state[j]);
    }
}

void sha256_digest_copy(const Sha256Ctx *ctx, uint8_t out[32]) {
    Sha256Ctx snap = *ctx;
    sha256_final(&snap, out);
}

void hmac_sha256(const uint8_t *key, size_t key_len,
                 const uint8_t *data, size_t data_len, uint8_t out[32]) {
    uint8_t kpad[64];
    memset(kpad, 0, 64);
    if (key_len > 64) {
        Sha256Ctx hc;
        sha256_init(&hc);
        sha256_update(&hc, key, key_len);
        sha256_final(&hc, kpad);
    } else if (key_len > 0) {
        memcpy(kpad, key, key_len);
    }
    uint8_t ipad[64], opad[64];
    for (size_t i = 0; i < 64; i++) {
        ipad[i] = kpad[i] ^ 0x36u;
        opad[i] = kpad[i] ^ 0x5cu;
    }
    uint8_t inner[32];
    Sha256Ctx ctx;
    sha256_init(&ctx);
    sha256_update(&ctx, ipad, 64);
    sha256_update(&ctx, data, data_len);
    sha256_final(&ctx, inner);

    sha256_init(&ctx);
    sha256_update(&ctx, opad, 64);
    sha256_update(&ctx, inner, 32);
    sha256_final(&ctx, out);
}

void hkdf_extract(const uint8_t *salt, size_t salt_len,
                  const uint8_t *ikm, size_t ikm_len, uint8_t prk[32]) {
    uint8_t zero_salt[32] = {0};
    if (!salt || salt_len == 0) {
        salt = zero_salt;
        salt_len = 32;
    }
    hmac_sha256(salt, salt_len, ikm, ikm_len, prk);
}

void hkdf_expand_label(const uint8_t secret[32], const char *label,
                       const uint8_t *ctx_hash, size_t ctx_len,
                       uint8_t *out, size_t out_len) {
    uint8_t hkdf_label[128];
    size_t llen = strlen(label);
    size_t pos = 0;
    hkdf_label[pos++] = uint8_t(out_len >> 8);
    hkdf_label[pos++] = uint8_t(out_len);
    hkdf_label[pos++] = uint8_t(6 + llen);
    memcpy(hkdf_label + pos, "tls13 ", 6);
    pos += 6;
    memcpy(hkdf_label + pos, label, llen);
    pos += llen;
    hkdf_label[pos++] = uint8_t(ctx_len);
    if (ctx_len > 0) {
        memcpy(hkdf_label + pos, ctx_hash, ctx_len);
        pos += ctx_len;
    }

    uint8_t prev[32];
    size_t generated = 0;
    uint8_t counter = 1;
    while (generated < out_len) {
        uint8_t msg[192];
        size_t mlen = 0;
        if (counter > 1) {
            memcpy(msg, prev, 32);
            mlen += 32;
        }
        memcpy(msg + mlen, hkdf_label, pos);
        mlen += pos;
        msg[mlen++] = counter++;
        hmac_sha256(secret, 32, msg, mlen, prev);
        size_t take = out_len - generated;
        if (take > 32) take = 32;
        memcpy(out + generated, prev, take);
        generated += take;
    }
}

void derive_secret(const uint8_t secret[32], const char *label,
                   const uint8_t transcript_hash[32], uint8_t out[32]) {
    hkdf_expand_label(secret, label, transcript_hash, 32, out, 32);
}

void expand_traffic_keys(TrafficKeys *tk) {
    hkdf_expand_label(tk->secret, "key", nullptr, 0, tk->key, 32);
    hkdf_expand_label(tk->secret, "iv", nullptr, 0, tk->iv, 12);
    tk->tx_seq = 0;
    tk->rx_seq = 0;
}

void update_traffic_secret(TrafficKeys *tk) {
    uint8_t next_secret[32];
    hkdf_expand_label(tk->secret, "traffic upd", nullptr, 0, next_secret, 32);
    memcpy(tk->secret, next_secret, 32);
    expand_traffic_keys(tk);
}

static void build_record_nonce(const uint8_t iv[12], uint64_t seq, uint8_t nonce[12]) {
    memcpy(nonce, iv, 12);
    for (int i = 0; i < 8; i++) {
        nonce[11 - i] ^= uint8_t(seq >> (i * 8));
    }
}

uint32_t seal_tls13_record(TrafficKeys *tk, ContentType inner_type,
                           const uint8_t *plain, uint32_t plen,
                           uint8_t *out_rec) {
    if (plen > 512) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::RecordOverflow));
    }
    uint8_t inner[520];
    if (plen > 0) memcpy(inner, plain, plen);
    inner[plen] = uint8_t(inner_type);
    uint32_t inner_len = plen + 1;
    uint16_t ct_len = uint16_t(inner_len + 16);

    // TLS 1.3 outer record header (5 bytes AAD)
    out_rec[0] = uint8_t(ContentType::ApplicationData);
    out_rec[1] = 0x03;
    out_rec[2] = 0x03;
    out_rec[3] = uint8_t(ct_len >> 8);
    out_rec[4] = uint8_t(ct_len);

    uint8_t nonce[12];
    build_record_nonce(tk->iv, tk->tx_seq, nonce);
    tk->tx_seq++;

    crypto_aead_ctx ctx;
    crypto_aead_init_ietf(&ctx, tk->key, nonce);
    crypto_aead_write(&ctx, out_rec + 5, out_rec + 5 + inner_len, out_rec, 5, inner, inner_len);
    crypto_wipe(&ctx, sizeof(ctx));

    return 5u + uint32_t(ct_len);
}

uint32_t unseal_tls13_record(TrafficKeys *tk, const uint8_t *rec, uint32_t rec_len,
                             ContentType *out_type, uint8_t *out_plain) {
    if (rec_len < 22 || rec[0] != uint8_t(ContentType::ApplicationData)) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::DecodeError));
    }
    uint16_t ct_len = uint16_t((uint16_t(rec[3]) << 8) | rec[4]);
    if (uint32_t(ct_len) + 5u != rec_len || ct_len < 17) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::RecordOverflow));
    }
    uint32_t inner_len = uint32_t(ct_len) - 16u;
    uint8_t nonce[12];
    build_record_nonce(tk->iv, tk->rx_seq, nonce);
    tk->rx_seq++;

    uint8_t inner[520];
    crypto_aead_ctx ctx;
    crypto_aead_init_ietf(&ctx, tk->key, nonce);
    int rc = crypto_aead_read(&ctx, inner, rec + 5 + inner_len, rec, 5, rec + 5, inner_len);
    crypto_wipe(&ctx, sizeof(ctx));
    if (rc != 0) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::BadRecordMac));
    }

    // Strip zero padding and extract TLSInnerPlaintext content type
    while (inner_len > 0 && inner[inner_len - 1] == 0) {
        inner_len--;
    }
    if (inner_len == 0) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::UnexpectedMessage));
    }
    *out_type = ContentType(inner[inner_len - 1]);
    uint32_t plen = inner_len - 1;
    if (plen > 0) memcpy(out_plain, inner, plen);
    return plen;
}

void encrypt_session_ticket(const uint8_t stek[16], const SessionTicket *plain_tkt,
                            uint8_t out_blob[96], uint32_t *out_len) {
    // Format: [16-byte IV][48-byte AES-CTR payload: 32B PSK + 4B lifetime + 4B age_add + 8B nonce][16-byte Poly1305/BLAKE2b tag]
    uint8_t iv[16];
    memset(iv, 0, 16);
    memcpy(iv, plain_tkt->nonce, 8);
    memcpy(out_blob, iv, 16);

    uint8_t body[48];
    memcpy(body, plain_tkt->resumption_psk, 32);
    memcpy(body + 32, &plain_tkt->lifetime, 4);
    memcpy(body + 36, &plain_tkt->age_add, 4);
    memcpy(body + 40, plain_tkt->nonce, 8);

    struct AES_ctx aes;
    AES_init_ctx_iv(&aes, stek, iv);
    AES_CTR_xcrypt_buffer(&aes, body, 48);
    memcpy(out_blob + 16, body, 48);

    uint8_t mac[32];
    hmac_sha256(stek, 16, out_blob, 64, mac);
    memcpy(out_blob + 64, mac, 16);
    *out_len = 80;
}

bool decrypt_session_ticket(const uint8_t stek[16], const uint8_t *blob, uint32_t len,
                            uint8_t out_psk[32]) {
    if (len != 80) return false;
    uint8_t expected_mac[32];
    hmac_sha256(stek, 16, blob, 64, expected_mac);
    if (crypto_verify16(expected_mac, blob + 64) != 0) {
        return false;
    }
    uint8_t body[48];
    memcpy(body, blob + 16, 48);
    struct AES_ctx aes;
    AES_init_ctx_iv(&aes, stek, blob);
    AES_CTR_xcrypt_buffer(&aes, body, 48);
    memcpy(out_psk, body, 32);
    return true;
}

} // namespace tls13
