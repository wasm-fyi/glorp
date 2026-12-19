#pragma once

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" {
#include "monocypher.h"
#include "aes.h"
}

namespace tls13 {

// RFC 8446 ContentType & HandshakeType
enum class ContentType : uint8_t {
    Invalid          = 0,
    ChangeCipherSpec = 20,
    Alert            = 21,
    Handshake        = 22,
    ApplicationData  = 23,
};

enum class HandshakeType : uint8_t {
    ClientHello         = 1,
    ServerHello         = 2,
    NewSessionTicket    = 4,
    EndOfEarlyData      = 5,
    EncryptedExtensions = 8,
    Certificate         = 11,
    CertificateVerify   = 15,
    Finished            = 20,
    KeyUpdate           = 24,
};

enum class AlertDesc : int32_t {
    UnexpectedMessage = 10,
    BadRecordMac      = 20,
    RecordOverflow    = 22,
    HandshakeFailure  = 40,
    IllegalParameter  = 47,
    DecodeError       = 50,
    DecryptError      = 51,
    ProtocolVersion   = 70,
};

// Continuation state IDs matching tls_cont_rt.wat
enum class ContState : int32_t {
    Done        = 0,
    ClientHello = 1,
    ServerHello = 2,
    EncExt      = 3,
    CertVerify  = 4,
    Finished    = 5,
    NewTicket   = 6,
    AppData     = 7,
};

struct Sha256Ctx {
    uint32_t state[8];
    uint64_t bitlen;
    uint8_t  buf[64];
    uint32_t buf_len;
};

struct TrafficKeys {
    uint8_t secret[32];
    uint8_t key[32];
    uint8_t iv[12];
    uint64_t tx_seq;
    uint64_t rx_seq;
};

struct SessionTicket {
    uint32_t lifetime;
    uint32_t age_add;
    uint8_t  nonce[8];
    uint8_t  ticket_blob[96]; // AES-128-CTR encrypted PSK + cipher + epoch + MAC
    uint32_t ticket_len;
    uint8_t  resumption_psk[32];
};

struct HandshakeMsg {
    uint8_t  type;
    uint16_t legacy_version;
    uint8_t  client_random[32];
    uint8_t  server_random[32];
    uint8_t  client_pub[32];
    uint8_t  server_pub[32];
    uint16_t cipher_suite;
    uint16_t supported_version;
    bool     has_psk;
    uint8_t  psk_binder[32];
    uint8_t  peer_finished[32];
    uint8_t  sig_tag[32];
    uint8_t  app_plain[256];
    uint32_t app_len;
    uint8_t  inject_fault; // 0=none, 1=bad_version, 2=bad_mac, 3=bad_binder, 4=unexpected_state
};

struct TlsSession {
    ContState expected_state;
    bool is_psk_resumption;
    bool handshake_complete;
    uint8_t role_id;

    // Transcript hash
    Sha256Ctx transcript;
    uint8_t transcript_ch_hash[32];
    uint8_t transcript_sh_hash[32];
    uint8_t transcript_sf_hash[32];

    // Ephemeral X25519 keys
    uint8_t client_priv[32];
    uint8_t client_pub[32];
    uint8_t server_priv[32];
    uint8_t server_pub[32];
    uint8_t shared_secret[32];

    // RFC 8446 Key Schedule
    uint8_t early_secret[32];
    uint8_t handshake_secret[32];
    uint8_t master_secret[32];
    uint8_t resumption_master[32];
    uint8_t binder_key[32];

    TrafficKeys client_hs;
    TrafficKeys server_hs;
    TrafficKeys client_app;
    TrafficKeys server_app;

    // Ticket Encryption Key (STEK)
    uint8_t stek_key[16];
    SessionTicket issued_ticket;

    // Counters and digest
    uint32_t records_sealed;
    uint32_t records_unsealed;
    uint32_t key_updates;
    uint32_t alerts_recovered;
    uint64_t digest;
};

// Crypto & RFC 8446 KDF primitives
void sha256_init(Sha256Ctx *ctx);
void sha256_update(Sha256Ctx *ctx, const uint8_t *data, size_t len);
void sha256_final(Sha256Ctx *ctx, uint8_t out[32]);
void sha256_digest_copy(const Sha256Ctx *ctx, uint8_t out[32]);

void hmac_sha256(const uint8_t *key, size_t key_len,
                 const uint8_t *data, size_t data_len, uint8_t out[32]);
void hkdf_extract(const uint8_t *salt, size_t salt_len,
                  const uint8_t *ikm, size_t ikm_len, uint8_t prk[32]);
void hkdf_expand_label(const uint8_t secret[32], const char *label,
                       const uint8_t *ctx_hash, size_t ctx_len,
                       uint8_t *out, size_t out_len);
void derive_secret(const uint8_t secret[32], const char *label,
                   const uint8_t transcript_hash[32], uint8_t out[32]);
void expand_traffic_keys(TrafficKeys *tk);
void update_traffic_secret(TrafficKeys *tk);

uint32_t seal_tls13_record(TrafficKeys *tk, ContentType inner_type,
                           const uint8_t *plain, uint32_t plen,
                           uint8_t *out_rec);
uint32_t unseal_tls13_record(TrafficKeys *tk, const uint8_t *rec, uint32_t rec_len,
                             ContentType *out_type, uint8_t *out_plain);

void encrypt_session_ticket(const uint8_t stek[16], const SessionTicket *plain_tkt,
                            uint8_t out_blob[96], uint32_t *out_len);
bool decrypt_session_ticket(const uint8_t stek[16], const uint8_t *blob, uint32_t len,
                            uint8_t out_psk[32]);

void tls_session_init(TlsSession *sess, uint64_t seed);

} // namespace tls13

extern "C" {
void tls_throw_fatal_alert(int32_t level, int32_t desc);
int32_t tls_dispatch_cont_ref(int32_t state, void *ctx, void *msg);
int32_t tls_run_fsm_guarded(int32_t start_state, void *ctx, void *msg);

int32_t tls_cont_client_hello(void *ctx, void *msg);
int32_t tls_cont_server_hello(void *ctx, void *msg);
int32_t tls_cont_enc_ext(void *ctx, void *msg);
int32_t tls_cont_cert_verify(void *ctx, void *msg);
int32_t tls_cont_finished(void *ctx, void *msg);
int32_t tls_cont_new_ticket(void *ctx, void *msg);
int32_t tls_cont_app_data(void *ctx, void *msg);
}
