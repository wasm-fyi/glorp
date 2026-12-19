#ifndef ODOH_H
#define ODOH_H

#include <stdint.h>
#include <stddef.h>

#define ODOH_VERSION       0x0001u
#define ODOH_MSG_QUERY     0x01u
#define ODOH_MSG_RESPONSE  0x02u

#define ODOH_KEM_X25519    0x0020u
#define ODOH_KDF_SHA256    0x0001u
#define ODOH_AEAD_CHACHA   0x0003u

#define ODOH_KEY_ID_LEN    32u
#define ODOH_NONCE_CACHE   256u

typedef struct {
    uint16_t version;
    uint16_t kem_id;
    uint16_t kdf_id;
    uint16_t aead_id;
    uint8_t  sk_target[32];
    uint8_t  pk_target[32];
    uint8_t  key_id[ODOH_KEY_ID_LEN];
} OdohTargetConfig;

typedef struct {
    uint64_t tags[ODOH_NONCE_CACHE];
    uint32_t head;
    uint32_t count;
} OdohNonceCache;

typedef struct {
    OdohTargetConfig configs[4];
    OdohNonceCache   nonce_cache;
} OdohContext;

void odoh_throw_fault(int32_t code);
uint64_t odoh_guarded_exchange(uint32_t ctx_ptr, int32_t idx, uint32_t status_ptr);
uint64_t odoh_process_c(uint32_t ctx_ptr, int32_t idx, uint32_t status_ptr);

void odoh_context_init(OdohContext *ctx, uint64_t seed);
size_t odoh_client_seal_query(
    const OdohTargetConfig *cfg,
    const uint8_t *ephem_sk,
    const uint8_t *dns_query,
    size_t dns_len,
    size_t pad_len,
    uint8_t *wire_out,
    size_t wire_cap,
    uint8_t *out_secret_key,
    uint8_t *out_enc_nonce
);

#endif
