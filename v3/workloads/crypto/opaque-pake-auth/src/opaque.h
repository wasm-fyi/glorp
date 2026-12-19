#ifndef OPAQUE_H
#define OPAQUE_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define OPAQUE_ENVELOPE_PT_LEN 64  /* client_sk(32) || client_pk(32) */

typedef struct {
    uint8_t sk_s[32];
    uint8_t pk_s[32];
    uint8_t oprf_seed[32];
} OpaqueServerSetup;

typedef struct {
    uint8_t credential_id[32];
    uint8_t masking_key[32];
    uint8_t client_pk[32];
    uint8_t env_nonce[12];
    uint8_t env_ct[OPAQUE_ENVELOPE_PT_LEN];
    uint8_t env_tag[16];
} OpaqueRegistrationRecord;

typedef struct {
    uint8_t blinded_element[32];
    uint8_t client_ephem_pk[32];
    uint8_t client_nonce[32];
} OpaqueKE1;

typedef struct {
    uint8_t blind[32];
    uint8_t client_ephem_sk[32];
    uint8_t client_ephem_pk[32];
    uint8_t client_nonce[32];
} OpaqueClientLoginState;

typedef struct {
    uint8_t evaluated_element[32];
    uint8_t masking_nonce[32];
    uint8_t masked_response[108]; /* server_pk(32) || env_nonce(12) || env_ct(64) */
    uint8_t env_tag[16];
    uint8_t server_nonce[32];
    uint8_t server_ephem_pk[32];
    uint8_t server_mac[64];
} OpaqueKE2;

typedef struct {
    uint8_t expected_client_mac[64];
    uint8_t session_key[64];
} OpaqueServerLoginState;

typedef struct {
    uint8_t client_mac[64];
} OpaqueKE3;

void opaque_server_setup(OpaqueServerSetup *srv, const uint8_t seed[64]);

bool opaque_register(
    const OpaqueServerSetup *srv,
    const uint8_t *password, size_t pwd_len,
    const uint8_t credential_id[32],
    const uint8_t blind_seed[64],
    const uint8_t env_nonce[12],
    OpaqueRegistrationRecord *rec_out,
    uint8_t export_key_out[64]
);

bool opaque_client_start_login(
    const uint8_t *password, size_t pwd_len,
    const uint8_t blind_seed[64],
    const uint8_t ephem_sk[32],
    const uint8_t client_nonce[32],
    OpaqueClientLoginState *st_out,
    OpaqueKE1 *ke1_out
);

bool opaque_server_respond_login(
    const OpaqueServerSetup *srv,
    const OpaqueRegistrationRecord *rec,
    const OpaqueKE1 *ke1,
    const uint8_t ephem_sk[32],
    const uint8_t server_nonce[32],
    const uint8_t masking_nonce[32],
    OpaqueServerLoginState *st_out,
    OpaqueKE2 *ke2_out
);

bool opaque_client_finish_login(
    const OpaqueClientLoginState *st,
    const OpaqueKE1 *ke1,
    const OpaqueKE2 *ke2,
    const uint8_t *password, size_t pwd_len,
    OpaqueKE3 *ke3_out,
    uint8_t session_key_out[64],
    uint8_t export_key_out[64]
);

bool opaque_server_finish_login(
    const OpaqueServerLoginState *st,
    const OpaqueKE3 *ke3
);

/* WasmGC + typed-function-references exports from opaque_gc.wat */
extern int32_t gc_run_opaque_session(
    const uint8_t *blind,
    const uint8_t *blinded_elem,
    const uint8_t *eval_elem,
    const uint8_t *rw,
    const uint8_t *env_nonce,
    const uint8_t *env_ct,
    const uint8_t *env_tag,
    const uint8_t *client_pk,
    const uint8_t *server_pk,
    const uint8_t *session_key,
    const uint8_t *client_mac,
    const uint8_t *server_mac,
    const uint8_t *transcript,
    uint64_t *digest_out
);

#endif
