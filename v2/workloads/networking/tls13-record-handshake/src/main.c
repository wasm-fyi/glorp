#include "glorp_shim.h"
#include "handshake.h"
#include "record_layer.h"
#include "extensions.h"
#include "hkdf_sha256.h"
#include "xxhash.h"
#include <string.h>

#define TLS_ASSERT(cond) do { if (!(cond)) __builtin_trap(); } while (0)

static uint64_t run_session_suite(uint32_t session_idx, uint64_t *rng) {
    uint8_t srv_ed_seed[32];
    for (int i = 0; i < 32; i++) {
        srv_ed_seed[i] = (uint8_t)(glorp_splitmix64(rng) & 0xffu);
    }

    TlsEndpoint *cli = (TlsEndpoint *)glorp_malloc(sizeof(TlsEndpoint));
    TlsEndpoint *srv = (TlsEndpoint *)glorp_malloc(sizeof(TlsEndpoint));
    uint8_t *wire_a = (uint8_t *)glorp_malloc(24576u);
    uint8_t *wire_b = (uint8_t *)glorp_malloc(24576u);
    uint8_t *plain_tx = (uint8_t *)glorp_malloc(8192u);
    uint8_t *plain_rx = (uint8_t *)glorp_malloc(8192u);

    const char *cli_alpn[3] = { "h3", "h2", "http/1.1" };
    const char *srv_alpn[2] = { "h2", "http/1.1" };
    const char *sni_hosts[4] = {
        "api.edge.glorp.dev",
        "payments.eu-west.example",
        "grpc.mesh.internal",
        "cdn.wasm-fyi.org"
    };
    const char *host = sni_hosts[session_idx & 3u];

    uint64_t h = 0x746c733133ULL ^ (uint64_t)session_idx;

    /* =====================================================================
     * Scenario A: Full 1-RTT Handshake + Fragmented AppData + KeyUpdate + NST
     * (Alternates direct X25519 vs HelloRetryRequest secp256r1 -> X25519)
     * ===================================================================== */
    bool force_hrr = (session_idx & 1u) != 0;
    tls_endpoint_init(cli, false, glorp_splitmix64(rng), srv_ed_seed);
    tls_endpoint_init(srv, true, glorp_splitmix64(rng), srv_ed_seed);

    size_t len_a = 0, len_b = 0;
    int rc = tls_client_build_ch(cli, host, cli_alpn, 3u, !force_hrr,
                                 NULL, 0, NULL, wire_a, 24576u, &len_a);
    TLS_ASSERT(rc == TLS_OK);

    bool sent_hrr = false;
    rc = tls_server_handle_ch(srv, wire_a, len_a, srv_alpn, 2u,
                              wire_b, 24576u, &len_b, &sent_hrr);
    TLS_ASSERT(rc == TLS_OK);

    bool got_hrr = false;
    uint8_t hrr_cookie[48];
    size_t hrr_cookie_len = 0;
    rc = tls_client_handle_server_flight(cli, wire_b, len_b,
                                         wire_a, 24576u, &len_a,
                                         &got_hrr, hrr_cookie, &hrr_cookie_len);
    TLS_ASSERT(rc == TLS_OK);

    if (force_hrr) {
        TLS_ASSERT(sent_hrr && got_hrr && hrr_cookie_len == 32u);
        h ^= XXH64(hrr_cookie, hrr_cookie_len, 0x485252u);

        /* ClientHello2 with X25519 key_share + returned stateless cookie */
        rc = tls_client_build_ch(cli, host, cli_alpn, 3u, true,
                                 hrr_cookie, hrr_cookie_len, NULL,
                                 wire_a, 24576u, &len_a);
        TLS_ASSERT(rc == TLS_OK);

        rc = tls_server_handle_ch(srv, wire_a, len_a, srv_alpn, 2u,
                                  wire_b, 24576u, &len_b, &sent_hrr);
        TLS_ASSERT(rc == TLS_OK && !sent_hrr);

        rc = tls_client_handle_server_flight(cli, wire_b, len_b,
                                             wire_a, 24576u, &len_a,
                                             &got_hrr, hrr_cookie, &hrr_cookie_len);
        TLS_ASSERT(rc == TLS_OK && !got_hrr);
    }

    /* Server verifies Client Finished and emits NewSessionTicket */
    size_t nst_len = 0;
    rc = tls_server_handle_client_finished(srv, wire_a, len_a, wire_b, 24576u, &nst_len);
    TLS_ASSERT(rc == TLS_OK);

    /* Mix negotiated ALPN + transcript hashes */
    uint8_t cli_th[32], srv_th[32];
    tls_transcript_hash(&cli->transcript, cli_th);
    tls_transcript_hash(&srv->transcript, srv_th);
    TLS_ASSERT(tls_ct_equal32_simd(cli_th, srv_th));
    h ^= XXH64(cli_th, 32u, session_idx + 1u);
    h ^= XXH64(cli->negotiated_alpn, cli->negotiated_alpn_len, 0x414c504eu);

    /* Server sends NewSessionTicket + 3.5KB fragmented AppData + KeyUpdate + 2KB post-update AppData + close_notify */
    size_t srv_stream_len = nst_len;
    size_t msg1_len = 3584u;
    size_t msg2_len = 2048u;
    for (size_t i = 0; i < msg1_len + msg2_len; i++) {
        plain_tx[i] = (uint8_t)((i * 73u + session_idx * 19u + 0x3du) & 0xffu);
    }

    size_t w1 = 0, wku = 0, w2 = 0, wcn = 0;
    rc = tls_record_write_fragmented(&srv->tx, TLS_CT_APPLICATION_DATA,
                                     plain_tx, msg1_len, 512u, 13u,
                                     wire_b + srv_stream_len, 24576u - srv_stream_len, &w1);
    TLS_ASSERT(rc == TLS_OK);
    srv_stream_len += w1;

    rc = tls_send_key_update(srv, false, wire_b + srv_stream_len, 24576u - srv_stream_len, &wku);
    TLS_ASSERT(rc == TLS_OK);
    srv_stream_len += wku;

    rc = tls_record_write_fragmented(&srv->tx, TLS_CT_APPLICATION_DATA,
                                     plain_tx + msg1_len, msg2_len, 640u, 7u,
                                     wire_b + srv_stream_len, 24576u - srv_stream_len, &w2);
    TLS_ASSERT(rc == TLS_OK);
    srv_stream_len += w2;

    rc = tls_send_close_notify(srv, wire_b + srv_stream_len, 24576u - srv_stream_len, &wcn);
    TLS_ASSERT(rc == TLS_OK);
    srv_stream_len += wcn;

    /* Client decrypts and processes the full server post-handshake stream */
    size_t app_rx_len = 0;
    uint32_t ku_cnt = 0, nst_cnt = 0;
    bool got_cn = false;
    rc = tls_recv_post_handshake(cli, wire_b, srv_stream_len,
                                 plain_rx, 8192u, &app_rx_len,
                                 &ku_cnt, &nst_cnt, &got_cn);
    TLS_ASSERT(rc == TLS_OK && app_rx_len == msg1_len + msg2_len &&
               ku_cnt == 1u && nst_cnt == 1u && got_cn &&
               memcmp(plain_rx, plain_tx, app_rx_len) == 0);
    h ^= XXH64(wire_b, srv_stream_len, 0x57495245u);
    h ^= XXH64(plain_rx, app_rx_len, 0x41505044u);

    /* =====================================================================
     * Scenario B: PSK-DHE Resumption using the issued NewSessionTicket!
     * ===================================================================== */
    TlsSessionTicket saved_cli_ticket = cli->received_ticket;
    TlsSessionTicket saved_srv_ticket = srv->psk_store;

    tls_endpoint_init(cli, false, glorp_splitmix64(rng), srv_ed_seed);
    tls_endpoint_init(srv, true, glorp_splitmix64(rng), srv_ed_seed);
    srv->psk_store = saved_srv_ticket;

    rc = tls_client_build_ch(cli, host, cli_alpn, 3u, true,
                             NULL, 0, &saved_cli_ticket,
                             wire_a, 24576u, &len_a);
    TLS_ASSERT(rc == TLS_OK);

    rc = tls_server_handle_ch(srv, wire_a, len_a, srv_alpn, 2u,
                              wire_b, 24576u, &len_b, &sent_hrr);
    TLS_ASSERT(rc == TLS_OK && srv->using_psk);

    rc = tls_client_handle_server_flight(cli, wire_b, len_b,
                                         wire_a, 24576u, &len_a,
                                         &got_hrr, hrr_cookie, &hrr_cookie_len);
    TLS_ASSERT(rc == TLS_OK && cli->using_psk);

    rc = tls_server_handle_client_finished(srv, wire_a, len_a, NULL, 0, &nst_len);
    TLS_ASSERT(rc == TLS_OK);

    /* Client -> Server encrypted HTTP/2 request frame over resumed PSK session */
    size_t req_wire_len = 0;
    rc = tls_record_write_fragmented(&cli->tx, TLS_CT_APPLICATION_DATA,
                                     plain_tx, 1536u, 384u, 9u,
                                     wire_a, 24576u, &req_wire_len);
    TLS_ASSERT(rc == TLS_OK);

    rc = tls_recv_post_handshake(srv, wire_a, req_wire_len,
                                 plain_rx, 8192u, &app_rx_len,
                                 &ku_cnt, &nst_cnt, &got_cn);
    TLS_ASSERT(rc == TLS_OK && app_rx_len == 1536u && memcmp(plain_rx, plain_tx, 1536u) == 0);
    h = (h << 7) ^ (h >> 57) ^ XXH64(wire_a, req_wire_len, 0x50534b31u);

    /* =====================================================================
     * Scenario C: Negative/Adversarial Alert Verification
     * ===================================================================== */
    /* 1. Tamper 1 bit of ciphertext -> MUST fail with TLS_ALERT_BAD_RECORD_MAC (-20) */
    wire_a[12] ^= 0x01u;
    int bad_mac_rc = tls_recv_post_handshake(srv, wire_a, req_wire_len,
                                             plain_rx, 8192u, &app_rx_len,
                                             &ku_cnt, &nst_cnt, &got_cn);
    TLS_ASSERT(bad_mac_rc == -(int)TLS_ALERT_BAD_RECORD_MAC);

    /* 2. ALPN mismatch -> MUST fail with TLS_ALERT_NO_APPLICATION_PROTOCOL (-120) */
    const char *bad_alpn[1] = { "spdy/3.1" };
    tls_endpoint_init(cli, false, glorp_splitmix64(rng), srv_ed_seed);
    tls_endpoint_init(srv, true, glorp_splitmix64(rng), srv_ed_seed);
    tls_client_build_ch(cli, host, bad_alpn, 1u, true, NULL, 0, NULL, wire_a, 24576u, &len_a);
    int bad_alpn_rc = tls_server_handle_ch(srv, wire_a, len_a, srv_alpn, 2u,
                                           wire_b, 24576u, &len_b, &sent_hrr);
    TLS_ASSERT(bad_alpn_rc == -(int)TLS_ALERT_NO_APPLICATION_PROTOCOL);

    /* 3. Duplicate extension TLV -> MUST fail with TLS_ALERT_ILLEGAL_PARAMETER (-47) */
    uint8_t dup_ext[12] = {
        0x00, 0x1c, 0x00, 0x02, 0x08, 0x00,
        0x00, 0x1c, 0x00, 0x02, 0x04, 0x00
    };
    TlsExtMap bad_map;
    int dup_rc = tls_ext_map_parse(dup_ext, sizeof(dup_ext), 0, &bad_map);
    TLS_ASSERT(dup_rc == -(int)TLS_ALERT_ILLEGAL_PARAMETER);

    h ^= (uint64_t)(-bad_mac_rc) * 0x9e3779b97f4a7c15ULL;
    h ^= (uint64_t)(-bad_alpn_rc) * 0xbf58476d1ce4e5b9ULL;
    h ^= (uint64_t)(-dup_rc) * 0x94d049bb133111ebULL;

    glorp_free(plain_rx);
    glorp_free(plain_tx);
    glorp_free(wire_b);
    glorp_free(wire_a);
    glorp_free(srv);
    glorp_free(cli);
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x544c533133524643ULL; /* "TLS13RFC" */
    uint64_t acc = 0xcbf29ce484222325ULL;
    for (uint32_t s = 0; s < 14u; s++) {
        uint64_t sh = run_session_suite(s, &rng);
        acc = ((acc << 11) | (acc >> 53)) ^ sh;
    }
    return acc;
}
