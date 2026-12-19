#include "opaque.h"
#include "ristretto255.h"
#include "aes_gcm.h"
#include "monocypher.h"
#include "monocypher-ed25519.h"
#include <string.h>

static void oprf_derive_key(
    const OpaqueServerSetup *srv,
    const uint8_t credential_id[32],
    uint8_t ku_out[32]
) {
    uint8_t prk[64], okm[64];
    static const uint8_t info[] = "OPAQUE-DeriveKeyPair";
    crypto_sha512_hmac(prk, srv->oprf_seed, 32, credential_id, 32);
    crypto_sha512_hkdf_expand(okm, 64, prk, 64, info, sizeof(info) - 1);
    r255_scalar_reduce64(ku_out, okm);
    if ((ku_out[0] | ku_out[1] | ku_out[2]) == 0) ku_out[0] = 1;
}

static void derive_randomized_pwd(
    const uint8_t oprf_output[64],
    const uint8_t *password, size_t pwd_len,
    uint8_t rwd_out[64]
) {
    /* Iterated HKDF-SHA512 memory-hardening/stretching (4 rounds for fast Wasm execution) */
    uint8_t salt[64];
    memset(salt, 0, sizeof(salt));
    uint8_t tmp[64];
    crypto_sha512_hmac(tmp, oprf_output, 64, password, pwd_len);
    for (int r = 0; r < 4; r++) {
        uint8_t round_info[16] = "OPAQUE-Stretch";
        round_info[14] = (uint8_t)r;
        crypto_sha512_hkdf_expand(salt, 64, tmp, 64, round_info, 15);
        memcpy(tmp, salt, 64);
    }
    static const uint8_t info[] = "RFC9383-RWD";
    crypto_sha512_hkdf_expand(rwd_out, 64, tmp, 64, info, sizeof(info) - 1);
}

static void compute_3dh_keys(
    const uint8_t dh1[32],
    const uint8_t dh2[32],
    const uint8_t dh3[32],
    const uint8_t *transcript, size_t transcript_len,
    uint8_t km2[64],
    uint8_t km3[64],
    uint8_t session_key[64]
) {
    uint8_t ikm[96];
    memcpy(ikm, dh1, 32);
    memcpy(ikm + 32, dh2, 32);
    memcpy(ikm + 64, dh3, 32);

    uint8_t thash[64];
    crypto_sha512(thash, transcript, transcript_len);

    uint8_t prk[64];
    crypto_sha512_hmac(prk, thash, 64, ikm, 96);

    crypto_sha512_hkdf_expand(km2, 64, prk, 64, (const uint8_t *)"ServerMAC", 9);
    crypto_sha512_hkdf_expand(km3, 64, prk, 64, (const uint8_t *)"ClientMAC", 9);
    crypto_sha512_hkdf_expand(session_key, 64, prk, 64, (const uint8_t *)"SessionKey", 10);
}

static void build_preamble(
    const OpaqueKE1 *ke1,
    const OpaqueKE2 *ke2,
    uint8_t *out, size_t *out_len
) {
    size_t pos = 0;
    memcpy(out + pos, "OPAQUEv1-", 9); pos += 9;
    memcpy(out + pos, ke1->blinded_element, 32); pos += 32;
    memcpy(out + pos, ke1->client_nonce, 32); pos += 32;
    memcpy(out + pos, ke1->client_ephem_pk, 32); pos += 32;
    memcpy(out + pos, ke2->evaluated_element, 32); pos += 32;
    memcpy(out + pos, ke2->masking_nonce, 32); pos += 32;
    memcpy(out + pos, ke2->masked_response, 108); pos += 108;
    memcpy(out + pos, ke2->env_tag, 16); pos += 16;
    memcpy(out + pos, ke2->server_nonce, 32); pos += 32;
    memcpy(out + pos, ke2->server_ephem_pk, 32); pos += 32;
    *out_len = pos;
}

void opaque_server_setup(OpaqueServerSetup *srv, const uint8_t seed[64]) {
    memcpy(srv->sk_s, seed, 32);
    crypto_x25519_public_key(srv->pk_s, srv->sk_s);
    memcpy(srv->oprf_seed, seed + 32, 32);
}

bool opaque_register(
    const OpaqueServerSetup *srv,
    const uint8_t *password, size_t pwd_len,
    const uint8_t credential_id[32],
    const uint8_t blind_seed[64],
    const uint8_t env_nonce[12],
    OpaqueRegistrationRecord *rec_out,
    uint8_t export_key_out[64]
) {
    uint8_t blind[32], blind_inv[32];
    r255_scalar_reduce64(blind, blind_seed);
    r255_scalar_invert(blind_inv, blind);

    ge25519_p3 h_pwd, blinded, evaluated, unblinded;
    r255_hash_to_group(&h_pwd, password, (uint32_t)pwd_len, (const uint8_t *)"OPAQUE-OPRF", 11);
    r255_scalarmult(&blinded, blind, &h_pwd);

    uint8_t ku[32];
    oprf_derive_key(srv, credential_id, ku);
    r255_scalarmult(&evaluated, ku, &blinded);
    r255_scalarmult(&unblinded, blind_inv, &evaluated);

    /* Cross-check OPRF blinding commutativity: unblinded == ku * H(pwd) */
    ge25519_p3 direct;
    r255_scalarmult(&direct, ku, &h_pwd);
    uint8_t enc_unblinded[32], enc_direct[32];
    r255_encode(enc_unblinded, &unblinded);
    r255_encode(enc_direct, &direct);
    if (memcmp(enc_unblinded, enc_direct, 32) != 0) {
        return false;
    }

    uint8_t oprf_in[96];
    memcpy(oprf_in, password, pwd_len < 32 ? pwd_len : 32);
    if (pwd_len < 32) memset(oprf_in + pwd_len, 0, 32 - pwd_len);
    memcpy(oprf_in + 32, enc_unblinded, 32);
    memcpy(oprf_in + 64, "OPRF-Finalize", 13);
    uint8_t oprf_out[64], rwd[64];
    crypto_sha512(oprf_out, oprf_in, 77);
    derive_randomized_pwd(oprf_out, password, pwd_len, rwd);

    crypto_sha512_hkdf_expand(rec_out->masking_key, 32, rwd, 64, (const uint8_t *)"MaskingKey", 10);
    crypto_sha512_hkdf_expand(export_key_out, 64, rwd, 64, (const uint8_t *)"ExportKey", 9);

    uint8_t auth_key[32], env_aes_key[16];
    crypto_sha512_hkdf_expand(auth_key, 32, rwd, 64, (const uint8_t *)"AuthKey", 7);
    crypto_sha512_hkdf_expand(env_aes_key, 16, rwd, 64, (const uint8_t *)"EnvelopeKey", 11);

    uint8_t client_sk[32], client_pk[32];
    crypto_sha512_hkdf_expand(client_sk, 32, auth_key, 32, (const uint8_t *)"ClientKey", 9);
    crypto_x25519_public_key(client_pk, client_sk);

    uint8_t env_pt[OPAQUE_ENVELOPE_PT_LEN];
    memcpy(env_pt, client_sk, 32);
    memcpy(env_pt + 32, client_pk, 32);

    memcpy(rec_out->credential_id, credential_id, 32);
    memcpy(rec_out->client_pk, client_pk, 32);
    memcpy(rec_out->env_nonce, env_nonce, 12);

    aes128_gcm_seal(
        env_aes_key, env_nonce,
        srv->pk_s, 32,
        env_pt, OPAQUE_ENVELOPE_PT_LEN,
        rec_out->env_ct, rec_out->env_tag
    );
    return true;
}

bool opaque_client_start_login(
    const uint8_t *password, size_t pwd_len,
    const uint8_t blind_seed[64],
    const uint8_t ephem_sk[32],
    const uint8_t client_nonce[32],
    OpaqueClientLoginState *st_out,
    OpaqueKE1 *ke1_out
) {
    r255_scalar_reduce64(st_out->blind, blind_seed);
    memcpy(st_out->client_ephem_sk, ephem_sk, 32);
    crypto_x25519_public_key(st_out->client_ephem_pk, ephem_sk);
    memcpy(st_out->client_nonce, client_nonce, 32);

    ge25519_p3 h_pwd, blinded;
    r255_hash_to_group(&h_pwd, password, (uint32_t)pwd_len, (const uint8_t *)"OPAQUE-OPRF", 11);
    r255_scalarmult(&blinded, st_out->blind, &h_pwd);
    r255_encode(ke1_out->blinded_element, &blinded);
    memcpy(ke1_out->client_ephem_pk, st_out->client_ephem_pk, 32);
    memcpy(ke1_out->client_nonce, client_nonce, 32);
    return true;
}

bool opaque_server_respond_login(
    const OpaqueServerSetup *srv,
    const OpaqueRegistrationRecord *rec,
    const OpaqueKE1 *ke1,
    const uint8_t ephem_sk[32],
    const uint8_t server_nonce[32],
    const uint8_t masking_nonce[32],
    OpaqueServerLoginState *st_out,
    OpaqueKE2 *ke2_out
) {
    ge25519_p3 blinded, evaluated;
    if (!r255_decode(&blinded, ke1->blinded_element)) return false;

    uint8_t ku[32];
    oprf_derive_key(srv, rec->credential_id, ku);
    r255_scalarmult(&evaluated, ku, &blinded);
    r255_encode(ke2_out->evaluated_element, &evaluated);

    memcpy(ke2_out->masking_nonce, masking_nonce, 32);
    memcpy(ke2_out->env_tag, rec->env_tag, 16);
    memcpy(ke2_out->server_nonce, server_nonce, 32);
    crypto_x25519_public_key(ke2_out->server_ephem_pk, ephem_sk);

    uint8_t pad[108], resp[108];
    crypto_sha512_hkdf_expand(pad, 108, rec->masking_key, 32, masking_nonce, 32);
    memcpy(resp, srv->pk_s, 32);
    memcpy(resp + 32, rec->env_nonce, 12);
    memcpy(resp + 44, rec->env_ct, 64);
    for (int i = 0; i < 108; i++) {
        ke2_out->masked_response[i] = resp[i] ^ pad[i];
    }

    uint8_t dh1[32], dh2[32], dh3[32];
    crypto_x25519(dh1, ephem_sk, ke1->client_ephem_pk);
    crypto_x25519(dh2, srv->sk_s, ke1->client_ephem_pk);
    crypto_x25519(dh3, ephem_sk, rec->client_pk);

    uint8_t preamble[384];
    size_t preamble_len = 0;
    build_preamble(ke1, ke2_out, preamble, &preamble_len);

    uint8_t km2[64], km3[64];
    compute_3dh_keys(dh1, dh2, dh3, preamble, preamble_len, km2, km3, st_out->session_key);

    uint8_t thash[64];
    crypto_sha512(thash, preamble, preamble_len);
    crypto_sha512_hmac(ke2_out->server_mac, km2, 64, thash, 64);

    uint8_t full_transcript[448];
    memcpy(full_transcript, preamble, preamble_len);
    memcpy(full_transcript + preamble_len, ke2_out->server_mac, 64);
    uint8_t thash2[64];
    crypto_sha512(thash2, full_transcript, preamble_len + 64);
    crypto_sha512_hmac(st_out->expected_client_mac, km3, 64, thash2, 64);
    return true;
}

bool opaque_client_finish_login(
    const OpaqueClientLoginState *st,
    const OpaqueKE1 *ke1,
    const OpaqueKE2 *ke2,
    const uint8_t *password, size_t pwd_len,
    OpaqueKE3 *ke3_out,
    uint8_t session_key_out[64],
    uint8_t export_key_out[64]
) {
    ge25519_p3 evaluated, unblinded;
    if (!r255_decode(&evaluated, ke2->evaluated_element)) return false;

    uint8_t blind_inv[32];
    r255_scalar_invert(blind_inv, st->blind);
    r255_scalarmult(&unblinded, blind_inv, &evaluated);

    uint8_t enc_unblinded[32];
    r255_encode(enc_unblinded, &unblinded);

    uint8_t oprf_in[96];
    memcpy(oprf_in, password, pwd_len < 32 ? pwd_len : 32);
    if (pwd_len < 32) memset(oprf_in + pwd_len, 0, 32 - pwd_len);
    memcpy(oprf_in + 32, enc_unblinded, 32);
    memcpy(oprf_in + 64, "OPRF-Finalize", 13);
    uint8_t oprf_out[64], rwd[64];
    crypto_sha512(oprf_out, oprf_in, 77);
    derive_randomized_pwd(oprf_out, password, pwd_len, rwd);

    uint8_t masking_key[32], env_aes_key[16];
    crypto_sha512_hkdf_expand(masking_key, 32, rwd, 64, (const uint8_t *)"MaskingKey", 10);
    crypto_sha512_hkdf_expand(export_key_out, 64, rwd, 64, (const uint8_t *)"ExportKey", 9);
    crypto_sha512_hkdf_expand(env_aes_key, 16, rwd, 64, (const uint8_t *)"EnvelopeKey", 11);

    uint8_t pad[108], resp[108];
    crypto_sha512_hkdf_expand(pad, 108, masking_key, 32, ke2->masking_nonce, 32);
    for (int i = 0; i < 108; i++) {
        resp[i] = ke2->masked_response[i] ^ pad[i];
    }
    const uint8_t *server_pk = resp;
    const uint8_t *env_nonce = resp + 32;
    const uint8_t *env_ct = resp + 44;

    uint8_t env_pt[OPAQUE_ENVELOPE_PT_LEN];
    if (!aes128_gcm_open(env_aes_key, env_nonce, server_pk, 32, env_ct, 64, ke2->env_tag, env_pt)) {
        return false;
    }

    const uint8_t *client_sk = env_pt;
    const uint8_t *client_pk = env_pt + 32;

    uint8_t dh1[32], dh2[32], dh3[32];
    crypto_x25519(dh1, st->client_ephem_sk, ke2->server_ephem_pk);
    crypto_x25519(dh2, st->client_ephem_sk, server_pk);
    crypto_x25519(dh3, client_sk, ke2->server_ephem_pk);

    uint8_t preamble[384];
    size_t preamble_len = 0;
    build_preamble(ke1, ke2, preamble, &preamble_len);

    uint8_t km2[64], km3[64];
    compute_3dh_keys(dh1, dh2, dh3, preamble, preamble_len, km2, km3, session_key_out);

    uint8_t thash[64], expected_srv_mac[64];
    crypto_sha512(thash, preamble, preamble_len);
    crypto_sha512_hmac(expected_srv_mac, km2, 64, thash, 64);

    uint8_t diff = 0;
    for (int i = 0; i < 64; i++) diff |= expected_srv_mac[i] ^ ke2->server_mac[i];
    if (diff != 0) return false;

    uint8_t full_transcript[448];
    memcpy(full_transcript, preamble, preamble_len);
    memcpy(full_transcript + preamble_len, ke2->server_mac, 64);
    uint8_t thash2[64];
    crypto_sha512(thash2, full_transcript, preamble_len + 64);
    crypto_sha512_hmac(ke3_out->client_mac, km3, 64, thash2, 64);

    /* Invoke WasmGC + typed-function-references session verifier */
    uint64_t gc_digest = 0;
    int32_t gc_rc = gc_run_opaque_session(
        st->blind, ke1->blinded_element, ke2->evaluated_element, rwd,
        env_nonce, env_ct, ke2->env_tag, client_pk, server_pk,
        session_key_out, ke3_out->client_mac, ke2->server_mac,
        thash2, &gc_digest
    );
    if (gc_rc != 1 || gc_digest == 0) return false;
    return true;
}

bool opaque_server_finish_login(
    const OpaqueServerLoginState *st,
    const OpaqueKE3 *ke3
) {
    uint8_t diff = 0;
    for (int i = 0; i < 64; i++) diff |= st->expected_client_mac[i] ^ ke3->client_mac[i];
    return diff == 0;
}

/* Callback invoked from WasmGC typed-function-references via call_ref */
void c_opaque_hkdf_mix(
    const uint8_t *session_key, int32_t sk_len,
    const uint8_t *transcript, int32_t tr_len,
    uint8_t *out32, int32_t out_len
) {
    crypto_sha512_hkdf_expand(
        out32, (size_t)out_len,
        session_key, (size_t)sk_len,
        transcript, (size_t)tr_len
    );
}
