#include "tls13.hpp"

using namespace tls13;

static void fill_msg_base(HandshakeMsg *msg, const TlsSession *sess, uint64_t seed) {
    memset(msg, 0, sizeof(*msg));
    msg->cipher_suite = 0x1303;
    msg->supported_version = 0x0304;
    memcpy(msg->client_pub, sess->client_pub, 32);
    memcpy(msg->server_pub, sess->server_pub, 32);

    uint64_t s = seed;
    for (uint32_t i = 0; i < 32; i += 8) {
        uint64_t r0 = glorp_splitmix64(&s);
        uint64_t r1 = glorp_splitmix64(&s);
        memcpy(msg->client_random + i, &r0, 8);
        memcpy(msg->server_random + i, &r1, 8);
    }
    msg->app_len = 128;
    for (uint32_t i = 0; i < msg->app_len; i += 8) {
        uint64_t r = glorp_splitmix64(&s);
        memcpy(msg->app_plain + i, &r, 8);
    }
}

static void compute_resumption_binder(const TlsSession *sess, const HandshakeMsg *msg,
                                      uint8_t out_binder[32]) {
    uint8_t empty_hash[32];
    Sha256Ctx es;
    sha256_init(&es);
    sha256_final(&es, empty_hash);

    uint8_t early[32], bkey[32], fkey[32];
    hkdf_extract(nullptr, 0, sess->issued_ticket.resumption_psk, 32, early);
    derive_secret(early, "res binder", empty_hash, bkey);
    hkdf_expand_label(bkey, "finished", nullptr, 0, fkey, 32);

    Sha256Ctx ch_sha;
    sha256_init(&ch_sha);
    uint8_t ch_body[68];
    memcpy(ch_body, msg->client_random, 32);
    memcpy(ch_body + 32, msg->client_pub, 32);
    ch_body[64] = uint8_t(msg->cipher_suite >> 8);
    ch_body[65] = uint8_t(msg->cipher_suite);
    ch_body[66] = uint8_t(msg->supported_version >> 8);
    ch_body[67] = uint8_t(msg->supported_version);
    uint8_t hdr[4] = {uint8_t(HandshakeType::ClientHello), 0, 0, 68};
    sha256_update(&ch_sha, hdr, 4);
    sha256_update(&ch_sha, ch_body, sizeof(ch_body));
    uint8_t ch_hash[32];
    sha256_final(&ch_sha, ch_hash);
    hmac_sha256(fkey, 32, ch_hash, 32, out_binder);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = 0x84461313CAFEBABEULL;
    TlsSession *sess = (TlsSession *)glorp_malloc(sizeof(TlsSession));
    HandshakeMsg *msg = (HandshakeMsg *)glorp_malloc(sizeof(HandshakeMsg));

    for (uint32_t round = 0; round < 6; round++) {
        uint64_t seed = 0x1304000000000001ULL + uint64_t(round) * 0x9E3779B97F4A7C15ULL;

        // 1) Full 1-RTT X25519 + ChaCha20-Poly1305 handshake -> NewSessionTicket -> AppData
        tls_session_init(sess, seed);
        fill_msg_base(msg, sess, seed ^ 0xA1);
        int32_t rc = tls_run_fsm_guarded(int32_t(ContState::ClientHello), sess, msg);
        if (rc != 0 || !sess->handshake_complete) {
            __builtin_trap();
        }
        SessionTicket saved_ticket = sess->issued_ticket;
        uint8_t server_stek[16];
        memcpy(server_stek, sess->stek_key, 16);

        // 2) PSK + ECDHE resumption handshake using the encrypted AES-CTR NewSessionTicket
        tls_session_init(sess, seed ^ 0x5555);
        memcpy(sess->stek_key, server_stek, 16);
        sess->issued_ticket = saved_ticket;
        fill_msg_base(msg, sess, seed ^ 0xB2);
        msg->has_psk = true;
        compute_resumption_binder(sess, msg, msg->psk_binder);
        rc = tls_run_fsm_guarded(int32_t(ContState::ClientHello), sess, msg);
        if (rc != 0 || !sess->is_psk_resumption) {
            __builtin_trap();
        }

        // 3) Single-step typed continuation dispatch via return_call_ref
        tls_session_init(sess, seed ^ 0x7777);
        fill_msg_base(msg, sess, seed ^ 0xC3);
        int32_t next = tls_dispatch_cont_ref(int32_t(ContState::ClientHello), sess, msg);
        if (next != int32_t(ContState::ServerHello)) {
            __builtin_trap();
        }

        // 4) Fatal Alert Unwinding via Wasm 3.0 try_table for all 4 fault modes
        for (uint8_t fault = 1; fault <= 4; fault++) {
            tls_session_init(sess, seed ^ uint64_t(fault * 0x1111));
            memcpy(sess->stek_key, server_stek, 16);
            sess->issued_ticket = saved_ticket;
            fill_msg_base(msg, sess, seed ^ uint64_t(fault * 0x2222));
            if (fault == 3) {
                msg->has_psk = true;
                compute_resumption_binder(sess, msg, msg->psk_binder);
            }
            msg->inject_fault = fault;
            int32_t alert_rc = tls_run_fsm_guarded(int32_t(ContState::ClientHello), sess, msg);
            if (alert_rc >= 0) {
                __builtin_trap();
            }
            sess->alerts_recovered++;
            acc = glorp_fnv1a64_u64(acc, uint64_t(uint32_t(alert_rc)));
        }

        uint64_t stats[4] = {
            sess->digest,
            (uint64_t(sess->records_sealed) << 32) | sess->records_unsealed,
            (uint64_t(sess->key_updates) << 32) | sess->alerts_recovered,
            uint64_t(saved_ticket.age_add),
        };
        acc = XXH64(stats, sizeof(stats), acc ^ round);
    }

    return acc;
}
