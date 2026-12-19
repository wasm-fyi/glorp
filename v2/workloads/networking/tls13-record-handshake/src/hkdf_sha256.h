#ifndef HKDF_SHA256_H
#define HKDF_SHA256_H

#include "tls_types.h"

typedef struct {
    uint32_t state[8];
    uint64_t bitlen;
    uint8_t buf[64];
    size_t buf_len;
} TlsSha256Ctx;

void tls_sha256_init(TlsSha256Ctx *ctx);
void tls_sha256_update(TlsSha256Ctx *ctx, const uint8_t *data, size_t len);
void tls_sha256_final(TlsSha256Ctx *ctx, uint8_t out[32]);
void tls_sha256(const uint8_t *data, size_t len, uint8_t out[32]);

void tls_hmac_sha256(const uint8_t *key, size_t key_len,
                     const uint8_t *msg, size_t msg_len,
                     uint8_t out[32]);

void tls_hkdf_extract(const uint8_t *salt, size_t salt_len,
                      const uint8_t *ikm, size_t ikm_len,
                      uint8_t prk[32]);

void tls_hkdf_expand_label(const uint8_t secret[32],
                           const char *label,
                           const uint8_t *context, size_t context_len,
                           uint8_t *out, size_t out_len);

void tls_derive_secret(const uint8_t secret[32],
                       const char *label,
                       const uint8_t transcript_hash[32],
                       uint8_t out[32]);

void tls_traffic_derive_keys(TlsTrafficState *st, const uint8_t secret[32]);
void tls_traffic_key_update(TlsTrafficState *st);

void tls_ks_init_early(TlsKeySchedule *ks, const uint8_t *psk, size_t psk_len);
void tls_ks_derive_handshake(TlsKeySchedule *ks, const uint8_t ecdhe_shared[32],
                             const uint8_t transcript_ch_sh[32]);
void tls_ks_derive_application(TlsKeySchedule *ks, const uint8_t transcript_sf[32]);
void tls_ks_derive_resumption(TlsKeySchedule *ks, const uint8_t transcript_cf[32]);

void tls_compute_finished_mac(const uint8_t base_secret[32],
                              const uint8_t transcript_hash[32],
                              uint8_t verify_data[32]);

/* SIMD128-accelerated 12-byte RFC 8446 §5.3 per-record nonce XOR (iv ^ seq_be64). */
void tls_build_record_nonce_simd(const uint8_t iv[12], uint64_t seq, uint8_t nonce[12]);

/* Constant-time 32-byte digest comparison using SIMD128 v128_xor + v128_any_true. */
bool tls_ct_equal32_simd(const uint8_t a[32], const uint8_t b[32]);

#endif /* HKDF_SHA256_H */
