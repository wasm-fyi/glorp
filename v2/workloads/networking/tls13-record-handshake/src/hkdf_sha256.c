#include "hkdf_sha256.h"
#include <string.h>
#include <wasm_simd128.h>

static const uint32_t SHA256_K[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
    0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
    0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
    0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
    0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
    0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static void sha256_compress(TlsSha256Ctx *ctx, const uint8_t block[64]) {
    uint32_t w[64];
    for (int i = 0; i < 16; i++) {
        w[i] = tls_read_u32(block + i * 4);
    }
    for (int i = 16; i < 64; i++) {
        uint32_t s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3);
        uint32_t s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }

    uint32_t a = ctx->state[0], b = ctx->state[1], c = ctx->state[2], d = ctx->state[3];
    uint32_t e = ctx->state[4], f = ctx->state[5], g = ctx->state[6], h = ctx->state[7];

    for (int i = 0; i < 64; i++) {
        uint32_t S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t temp1 = h + S1 + ch + SHA256_K[i] + w[i];
        uint32_t S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t temp2 = S0 + maj;

        h = g; g = f; f = e; e = d + temp1;
        d = c; c = b; b = a; a = temp1 + temp2;
    }

    ctx->state[0] += a; ctx->state[1] += b; ctx->state[2] += c; ctx->state[3] += d;
    ctx->state[4] += e; ctx->state[5] += f; ctx->state[6] += g; ctx->state[7] += h;
}

void tls_sha256_init(TlsSha256Ctx *ctx) {
    ctx->state[0] = 0x6a09e667u; ctx->state[1] = 0xbb67ae85u;
    ctx->state[2] = 0x3c6ef372u; ctx->state[3] = 0xa54ff53au;
    ctx->state[4] = 0x510e527fu; ctx->state[5] = 0x9b05688cu;
    ctx->state[6] = 0x1f83d9abu; ctx->state[7] = 0x5be0cd19u;
    ctx->bitlen = 0;
    ctx->buf_len = 0;
}

void tls_sha256_update(TlsSha256Ctx *ctx, const uint8_t *data, size_t len) {
    ctx->bitlen += (uint64_t)len * 8u;
    size_t i = 0;
    if (ctx->buf_len > 0) {
        size_t need = 64u - ctx->buf_len;
        if (len < need) {
            memcpy(ctx->buf + ctx->buf_len, data, len);
            ctx->buf_len += len;
            return;
        }
        memcpy(ctx->buf + ctx->buf_len, data, need);
        sha256_compress(ctx, ctx->buf);
        ctx->buf_len = 0;
        i += need;
    }
    while (i + 64u <= len) {
        sha256_compress(ctx, data + i);
        i += 64u;
    }
    if (i < len) {
        ctx->buf_len = len - i;
        memcpy(ctx->buf, data + i, ctx->buf_len);
    }
}

void tls_sha256_final(TlsSha256Ctx *ctx, uint8_t out[32]) {
    ctx->buf[ctx->buf_len++] = 0x80u;
    if (ctx->buf_len > 56u) {
        memset(ctx->buf + ctx->buf_len, 0, 64u - ctx->buf_len);
        sha256_compress(ctx, ctx->buf);
        ctx->buf_len = 0;
    }
    memset(ctx->buf + ctx->buf_len, 0, 56u - ctx->buf_len);
    for (int i = 0; i < 8; i++) {
        ctx->buf[56 + i] = (uint8_t)(ctx->bitlen >> (56 - i * 8));
    }
    sha256_compress(ctx, ctx->buf);
    for (int i = 0; i < 8; i++) {
        tls_write_u32(out + i * 4, ctx->state[i]);
    }
}

void tls_sha256(const uint8_t *data, size_t len, uint8_t out[32]) {
    TlsSha256Ctx ctx;
    tls_sha256_init(&ctx);
    tls_sha256_update(&ctx, data, len);
    tls_sha256_final(&ctx, out);
}

void tls_hmac_sha256(const uint8_t *key, size_t key_len,
                     const uint8_t *msg, size_t msg_len,
                     uint8_t out[32]) {
    uint8_t k_pad[64];
    memset(k_pad, 0, sizeof(k_pad));
    if (key_len > 64u) {
        tls_sha256(key, key_len, k_pad);
    } else if (key_len > 0) {
        memcpy(k_pad, key, key_len);
    }

    uint8_t i_pad[64], o_pad[64];
    v128_t v_ipad = wasm_i8x16_splat(0x36);
    v128_t v_opad = wasm_i8x16_splat(0x5c);
    for (int i = 0; i < 64; i += 16) {
        v128_t vk = wasm_v128_load(k_pad + i);
        wasm_v128_store(i_pad + i, wasm_v128_xor(vk, v_ipad));
        wasm_v128_store(o_pad + i, wasm_v128_xor(vk, v_opad));
    }

    uint8_t inner[32];
    TlsSha256Ctx ctx;
    tls_sha256_init(&ctx);
    tls_sha256_update(&ctx, i_pad, 64u);
    tls_sha256_update(&ctx, msg, msg_len);
    tls_sha256_final(&ctx, inner);

    tls_sha256_init(&ctx);
    tls_sha256_update(&ctx, o_pad, 64u);
    tls_sha256_update(&ctx, inner, 32u);
    tls_sha256_final(&ctx, out);
}

void tls_hkdf_extract(const uint8_t *salt, size_t salt_len,
                      const uint8_t *ikm, size_t ikm_len,
                      uint8_t prk[32]) {
    uint8_t zeros[32];
    if (!salt || salt_len == 0) {
        memset(zeros, 0, sizeof(zeros));
        salt = zeros;
        salt_len = 32u;
    }
    tls_hmac_sha256(salt, salt_len, ikm, ikm_len, prk);
}

void tls_hkdf_expand_label(const uint8_t secret[32],
                           const char *label,
                           const uint8_t *context, size_t context_len,
                           uint8_t *out, size_t out_len) {
    /* RFC 8446 §7.1 HkdfLabel: uint16 length, opaque label = "tls13 " + label, opaque context */
    uint8_t info[160];
    size_t l_len = strlen(label);
    size_t full_label_len = 6u + l_len;
    size_t pos = 0;

    tls_write_u16(info + pos, (uint16_t)out_len);
    pos += 2;
    info[pos++] = (uint8_t)full_label_len;
    memcpy(info + pos, "tls13 ", 6u);
    pos += 6u;
    memcpy(info + pos, label, l_len);
    pos += l_len;
    info[pos++] = (uint8_t)context_len;
    if (context_len > 0 && context) {
        memcpy(info + pos, context, context_len);
        pos += context_len;
    }

    uint8_t t[32];
    uint8_t block_in[200];
    size_t generated = 0;
    uint8_t counter = 1;
    while (generated < out_len) {
        size_t bpos = 0;
        if (counter > 1) {
            memcpy(block_in, t, 32u);
            bpos = 32u;
        }
        memcpy(block_in + bpos, info, pos);
        bpos += pos;
        block_in[bpos++] = counter;
        tls_hmac_sha256(secret, 32u, block_in, bpos, t);
        size_t take = out_len - generated;
        if (take > 32u) take = 32u;
        memcpy(out + generated, t, take);
        generated += take;
        counter++;
    }
}

void tls_derive_secret(const uint8_t secret[32],
                       const char *label,
                       const uint8_t transcript_hash[32],
                       uint8_t out[32]) {
    tls_hkdf_expand_label(secret, label, transcript_hash, 32u, out, 32u);
}

void tls_traffic_derive_keys(TlsTrafficState *st, const uint8_t secret[32]) {
    memcpy(st->secret, secret, 32u);
    tls_hkdf_expand_label(secret, "key", NULL, 0, st->key, 32u);
    tls_hkdf_expand_label(secret, "iv", NULL, 0, st->iv, 12u);
    st->seq = 0;
    st->active = true;
}

void tls_traffic_key_update(TlsTrafficState *st) {
    uint8_t next_secret[32];
    tls_hkdf_expand_label(st->secret, "traffic upd", NULL, 0, next_secret, 32u);
    tls_traffic_derive_keys(st, next_secret);
}

void tls_ks_init_early(TlsKeySchedule *ks, const uint8_t *psk, size_t psk_len) {
    uint8_t zeros[32];
    memset(zeros, 0, sizeof(zeros));
    const uint8_t *ikm = (psk && psk_len > 0) ? psk : zeros;
    size_t ikm_len = (psk && psk_len > 0) ? psk_len : 32u;
    tls_hkdf_extract(zeros, 32u, ikm, ikm_len, ks->early_secret);

    uint8_t empty_hash[32];
    tls_sha256(NULL, 0, empty_hash);
    tls_derive_secret(ks->early_secret, "res binder", empty_hash, ks->binder_key);
}

void tls_ks_derive_handshake(TlsKeySchedule *ks, const uint8_t ecdhe_shared[32],
                             const uint8_t transcript_ch_sh[32]) {
    uint8_t empty_hash[32];
    uint8_t derived[32];
    tls_sha256(NULL, 0, empty_hash);
    tls_derive_secret(ks->early_secret, "derived", empty_hash, derived);
    tls_hkdf_extract(derived, 32u, ecdhe_shared, 32u, ks->handshake_secret);
    tls_derive_secret(ks->handshake_secret, "c hs traffic", transcript_ch_sh, ks->c_hs_secret);
    tls_derive_secret(ks->handshake_secret, "s hs traffic", transcript_ch_sh, ks->s_hs_secret);
}

void tls_ks_derive_application(TlsKeySchedule *ks, const uint8_t transcript_sf[32]) {
    uint8_t empty_hash[32];
    uint8_t derived[32];
    uint8_t zeros[32];
    memset(zeros, 0, sizeof(zeros));
    tls_sha256(NULL, 0, empty_hash);
    tls_derive_secret(ks->handshake_secret, "derived", empty_hash, derived);
    tls_hkdf_extract(derived, 32u, zeros, 32u, ks->master_secret);
    tls_derive_secret(ks->master_secret, "c ap traffic", transcript_sf, ks->c_app_secret);
    tls_derive_secret(ks->master_secret, "s ap traffic", transcript_sf, ks->s_app_secret);
}

void tls_ks_derive_resumption(TlsKeySchedule *ks, const uint8_t transcript_cf[32]) {
    tls_derive_secret(ks->master_secret, "res master", transcript_cf, ks->resumption_secret);
}

void tls_compute_finished_mac(const uint8_t base_secret[32],
                              const uint8_t transcript_hash[32],
                              uint8_t verify_data[32]) {
    uint8_t finished_key[32];
    tls_hkdf_expand_label(base_secret, "finished", NULL, 0, finished_key, 32u);
    tls_hmac_sha256(finished_key, 32u, transcript_hash, 32u, verify_data);
}

void tls_build_record_nonce_simd(const uint8_t iv[12], uint64_t seq, uint8_t nonce[12]) {
    uint8_t padded_iv[16];
    uint8_t padded_seq[16];
    uint8_t out16[16];
    memset(padded_iv, 0, 16u);
    memset(padded_seq, 0, 16u);
    memcpy(padded_iv, iv, 12u);
    for (int i = 0; i < 8; i++) {
        padded_seq[4 + i] = (uint8_t)(seq >> (56 - i * 8));
    }
    v128_t va = wasm_v128_load(padded_iv);
    v128_t vb = wasm_v128_load(padded_seq);
    wasm_v128_store(out16, wasm_v128_xor(va, vb));
    memcpy(nonce, out16, 12u);
}

bool tls_ct_equal32_simd(const uint8_t a[32], const uint8_t b[32]) {
    v128_t d0 = wasm_v128_xor(wasm_v128_load(a), wasm_v128_load(b));
    v128_t d1 = wasm_v128_xor(wasm_v128_load(a + 16), wasm_v128_load(b + 16));
    return !wasm_v128_any_true(wasm_v128_or(d0, d1));
}
