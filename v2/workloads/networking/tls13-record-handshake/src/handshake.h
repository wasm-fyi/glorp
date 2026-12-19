#ifndef HANDSHAKE_H
#define HANDSHAKE_H

#include "tls_types.h"

typedef enum {
    TLS_STATE_START = 0,
    TLS_STATE_CLIENT_HELLO_SENT,
    TLS_STATE_CLIENT_WAIT_SH,
    TLS_STATE_CLIENT_WAIT_EE,
    TLS_STATE_CLIENT_WAIT_CERT,
    TLS_STATE_CLIENT_WAIT_CV,
    TLS_STATE_CLIENT_WAIT_FINISHED,
    TLS_STATE_SERVER_WAIT_CH,
    TLS_STATE_SERVER_WAIT_CH2,
    TLS_STATE_SERVER_WAIT_FINISHED,
    TLS_STATE_CONNECTED,
    TLS_STATE_CLOSED
} TlsHsState;

typedef struct {
    uint8_t identity[48];
    uint16_t identity_len;
    uint8_t psk[32];
    uint32_t ticket_age_add;
    bool valid;
} TlsSessionTicket;

typedef struct {
    bool is_server;
    TlsHsState state;
    TlsTranscript transcript;
    TlsKeySchedule ks;
    TlsTrafficState tx;
    TlsTrafficState rx;

    uint8_t client_random[32];
    uint8_t server_random[32];
    uint8_t session_id[32];
    uint8_t x25519_sk[32];
    uint8_t x25519_pk[32];
    uint8_t peer_x25519_pk[32];

    /* Server Ed25519 identity keypair + client trusted server pubkey */
    uint8_t ed25519_sk[64];
    uint8_t ed25519_pk[32];
    uint8_t trusted_server_pk[32];

    uint16_t negotiated_cipher;
    uint16_t negotiated_group;
    uint16_t peer_record_limit;
    char negotiated_alpn[24];
    uint8_t negotiated_alpn_len;
    char sni_host[64];

    bool using_psk;
    bool hrr_performed;
    uint8_t expected_cookie[32];
    uint8_t cookie_len;

    TlsSessionTicket psk_store;
    TlsSessionTicket received_ticket;
} TlsEndpoint;

void tls_transcript_reset(TlsTranscript *t);
int tls_transcript_append(TlsTranscript *t, const uint8_t *msg, size_t len);
void tls_transcript_hash(const TlsTranscript *t, uint8_t out[32]);
/* RFC 8446 §4.4.1 synthetic message_hash rewrite on HelloRetryRequest */
int tls_transcript_apply_hrr_hash(TlsTranscript *t);

void tls_endpoint_init(TlsEndpoint *ep, bool is_server, uint64_t seed,
                       const uint8_t server_ed25519_seed[32]);

/* Client generates ClientHello (initial, HRR retry, or PSK resumption). */
int tls_client_build_ch(TlsEndpoint *cli,
                        const char *sni,
                        const char *const *alpn_protos, size_t alpn_count,
                        bool offer_x25519,
                        const uint8_t *cookie, size_t cookie_len,
                        const TlsSessionTicket *psk_ticket,
                        uint8_t *out_wire, size_t out_cap, size_t *out_len);

/* Server processes ClientHello record and writes either HRR or full ServerHello..Finished flight. */
int tls_server_handle_ch(TlsEndpoint *srv,
                         const uint8_t *in_wire, size_t in_len,
                         const char *const *server_alpn, size_t server_alpn_count,
                         uint8_t *out_wire, size_t out_cap, size_t *out_len,
                         bool *out_sent_hrr);

/* Client processes ServerHello/HRR + encrypted server flight and writes Client Finished (if not HRR). */
int tls_client_handle_server_flight(TlsEndpoint *cli,
                                    const uint8_t *in_wire, size_t in_len,
                                    uint8_t *out_wire, size_t out_cap, size_t *out_len,
                                    bool *out_got_hrr,
                                    uint8_t out_hrr_cookie[48], size_t *out_hrr_cookie_len);

/* Server processes Client Finished and optionally emits NewSessionTicket. */
int tls_server_handle_client_finished(TlsEndpoint *srv,
                                      const uint8_t *in_wire, size_t in_len,
                                      uint8_t *out_nst_wire, size_t out_cap, size_t *out_nst_len);

/* Post-handshake: send/receive KeyUpdate, NewSessionTicket, and encrypted ApplicationData. */
int tls_send_key_update(TlsEndpoint *ep, bool request_peer_update,
                        uint8_t *out_wire, size_t out_cap, size_t *out_len);
int tls_recv_post_handshake(TlsEndpoint *ep,
                            const uint8_t *in_wire, size_t in_len,
                            uint8_t *out_app_buf, size_t app_cap, size_t *out_app_len,
                            uint32_t *out_key_updates, uint32_t *out_tickets,
                            bool *out_close_notify);
int tls_send_close_notify(TlsEndpoint *ep,
                          uint8_t *out_wire, size_t out_cap, size_t *out_len);

#endif /* HANDSHAKE_H */
