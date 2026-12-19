#include "tls13.hpp"

namespace tls13 {

void tls_session_init(TlsSession *sess, uint64_t seed) {
    memset(sess, 0, sizeof(*sess));
    sess->expected_state = ContState::ClientHello;
    sha256_init(&sess->transcript);
    sess->digest = 0x8446130000000001ULL ^ seed;

    uint64_t s = seed;
    for (uint32_t i = 0; i < 32; i += 8) {
        uint64_t r0 = glorp_splitmix64(&s);
        uint64_t r1 = glorp_splitmix64(&s);
        memcpy(sess->client_priv + i, &r0, 8);
        memcpy(sess->server_priv + i, &r1, 8);
    }
    crypto_x25519_public_key(sess->client_pub, sess->client_priv);
    crypto_x25519_public_key(sess->server_pub, sess->server_priv);

    for (uint32_t i = 0; i < 16; i += 8) {
        uint64_t r = glorp_splitmix64(&s);
        memcpy(sess->stek_key + i, &r, 8);
    }
}

static void mix_transcript(TlsSession *sess, uint8_t htype, const uint8_t *body, uint32_t len) {
    uint8_t hdr[4] = {htype, uint8_t(len >> 16), uint8_t(len >> 8), uint8_t(len)};
    sha256_update(&sess->transcript, hdr, 4);
    if (len > 0) sha256_update(&sess->transcript, body, len);
}

static void check_state(const TlsSession *sess, ContState want) {
    if (sess->expected_state != want) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::UnexpectedMessage));
    }
}

} // namespace tls13

using namespace tls13;

extern "C" int32_t tls_cont_client_hello(void *ctx_p, void *msg_p) {
    TlsSession *sess = (TlsSession *)ctx_p;
    HandshakeMsg *msg = (HandshakeMsg *)msg_p;
    check_state(sess, ContState::ClientHello);

    if (msg->inject_fault == 1 || msg->supported_version != 0x0304) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::ProtocolVersion));
    }
    if (msg->cipher_suite != 0x1303) { // TLS_CHACHA20_POLY1305_SHA256
        tls_throw_fatal_alert(2, int32_t(AlertDesc::HandshakeFailure));
    }

    uint8_t empty_hash[32];
    Sha256Ctx empty_sha;
    sha256_init(&empty_sha);
    sha256_final(&empty_sha, empty_hash);

    if (msg->has_psk) {
        uint8_t psk[32];
        if (!decrypt_session_ticket(sess->stek_key, sess->issued_ticket.ticket_blob,
                                    sess->issued_ticket.ticket_len, psk)) {
            tls_throw_fatal_alert(2, int32_t(AlertDesc::DecryptError));
        }
        sess->is_psk_resumption = true;
        hkdf_extract(nullptr, 0, psk, 32, sess->early_secret);
        derive_secret(sess->early_secret, "res binder", empty_hash, sess->binder_key);
    } else {
        uint8_t zero_psk[32] = {0};
        sess->is_psk_resumption = false;
        hkdf_extract(nullptr, 0, zero_psk, 32, sess->early_secret);
    }

    uint8_t ch_body[68];
    memcpy(ch_body, msg->client_random, 32);
    memcpy(ch_body + 32, msg->client_pub, 32);
    ch_body[64] = uint8_t(msg->cipher_suite >> 8);
    ch_body[65] = uint8_t(msg->cipher_suite);
    ch_body[66] = uint8_t(msg->supported_version >> 8);
    ch_body[67] = uint8_t(msg->supported_version);
    mix_transcript(sess, uint8_t(HandshakeType::ClientHello), ch_body, sizeof(ch_body));
    sha256_digest_copy(&sess->transcript, sess->transcript_ch_hash);

    if (msg->has_psk) {
        uint8_t finished_key[32];
        hkdf_expand_label(sess->binder_key, "finished", nullptr, 0, finished_key, 32);
        uint8_t expected_binder[32];
        hmac_sha256(finished_key, 32, sess->transcript_ch_hash, 32, expected_binder);
        if (msg->inject_fault == 3 || crypto_verify32(expected_binder, msg->psk_binder) != 0) {
            tls_throw_fatal_alert(2, int32_t(AlertDesc::DecryptError));
        }
    }

    sess->digest = XXH64(sess->transcript_ch_hash, 32, sess->digest);
    sess->expected_state = ContState::ServerHello;
    return int32_t(ContState::ServerHello);
}

extern "C" int32_t tls_cont_server_hello(void *ctx_p, void *msg_p) {
    TlsSession *sess = (TlsSession *)ctx_p;
    HandshakeMsg *msg = (HandshakeMsg *)msg_p;
    check_state(sess, ContState::ServerHello);

    if (msg->inject_fault == 4) {
        // Force out-of-order transition to trigger unexpected_message in next step
        sess->expected_state = ContState::Finished;
        return int32_t(ContState::EncExt);
    }

    uint8_t sh_body[66];
    memcpy(sh_body, msg->server_random, 32);
    memcpy(sh_body + 32, msg->server_pub, 32);
    sh_body[64] = uint8_t(msg->cipher_suite >> 8);
    sh_body[65] = uint8_t(msg->cipher_suite);
    mix_transcript(sess, uint8_t(HandshakeType::ServerHello), sh_body, sizeof(sh_body));
    sha256_digest_copy(&sess->transcript, sess->transcript_sh_hash);

    // X25519 ECDHE shared secret
    crypto_x25519(sess->shared_secret, sess->client_priv, msg->server_pub);
    // Verify symmetric agreement with server_priv * client_pub
    uint8_t server_ss[32];
    crypto_x25519(server_ss, sess->server_priv, msg->client_pub);
    if (crypto_verify32(sess->shared_secret, server_ss) != 0) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::IllegalParameter));
    }

    uint8_t empty_hash[32];
    Sha256Ctx empty_sha;
    sha256_init(&empty_sha);
    sha256_final(&empty_sha, empty_hash);

    uint8_t derived[32];
    derive_secret(sess->early_secret, "derived", empty_hash, derived);
    hkdf_extract(derived, 32, sess->shared_secret, 32, sess->handshake_secret);

    derive_secret(sess->handshake_secret, "c hs traffic", sess->transcript_sh_hash, sess->client_hs.secret);
    derive_secret(sess->handshake_secret, "s hs traffic", sess->transcript_sh_hash, sess->server_hs.secret);
    expand_traffic_keys(&sess->client_hs);
    expand_traffic_keys(&sess->server_hs);

    sess->digest = XXH64(sess->handshake_secret, 32, sess->digest);
    sess->expected_state = ContState::EncExt;
    return int32_t(ContState::EncExt);
}

extern "C" int32_t tls_cont_enc_ext(void *ctx_p, void *msg_p) {
    TlsSession *sess = (TlsSession *)ctx_p;
    HandshakeMsg *msg = (HandshakeMsg *)msg_p;
    check_state(sess, ContState::EncExt);
    (void)msg;

    static const uint8_t ee_payload[12] = {'a','l','p','n',':','h','2',',','h','t','t','p'};
    uint8_t rec[640], plain[520];
    uint32_t rlen = seal_tls13_record(&sess->server_hs, ContentType::Handshake,
                                      ee_payload, sizeof(ee_payload), rec);
    sess->records_sealed++;
    ContentType ct = ContentType::Invalid;
    uint32_t plen = unseal_tls13_record(&sess->server_hs, rec, rlen, &ct, plain);
    // Re-sync server_hs seq for next record by resetting seq (server->client simulation)
    if (ct != ContentType::Handshake || plen != sizeof(ee_payload)) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::DecodeError));
    }
    sess->records_unsealed++;
    mix_transcript(sess, uint8_t(HandshakeType::EncryptedExtensions), plain, plen);

    sess->expected_state = sess->is_psk_resumption ? ContState::Finished : ContState::CertVerify;
    return int32_t(sess->expected_state);
}

extern "C" int32_t tls_cont_cert_verify(void *ctx_p, void *msg_p) {
    TlsSession *sess = (TlsSession *)ctx_p;
    HandshakeMsg *msg = (HandshakeMsg *)msg_p;
    check_state(sess, ContState::CertVerify);

    uint8_t th[32];
    sha256_digest_copy(&sess->transcript, th);
    uint8_t cv_body[32];
    hmac_sha256(sess->server_hs.secret, 32, th, 32, cv_body);

    uint8_t rec[640], plain[520];
    uint32_t rlen = seal_tls13_record(&sess->server_hs, ContentType::Handshake, cv_body, 32, rec);
    sess->records_sealed++;
    if (msg->inject_fault == 2) {
        rec[rlen - 3] ^= 0x5Au; // Corrupt AEAD Poly1305 tag -> BadRecordMac
    }
    ContentType ct = ContentType::Invalid;
    uint32_t plen = unseal_tls13_record(&sess->server_hs, rec, rlen, &ct, plain);
    if (ct != ContentType::Handshake || plen != 32) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::DecryptError));
    }
    sess->records_unsealed++;
    mix_transcript(sess, uint8_t(HandshakeType::CertificateVerify), plain, plen);

    sess->expected_state = ContState::Finished;
    return int32_t(ContState::Finished);
}

extern "C" int32_t tls_cont_finished(void *ctx_p, void *msg_p) {
    TlsSession *sess = (TlsSession *)ctx_p;
    (void)msg_p;
    check_state(sess, ContState::Finished);

    uint8_t fin_key[32], th[32], verify_data[32];
    hkdf_expand_label(sess->server_hs.secret, "finished", nullptr, 0, fin_key, 32);
    sha256_digest_copy(&sess->transcript, th);
    hmac_sha256(fin_key, 32, th, 32, verify_data);

    uint8_t rec[640], plain[520];
    uint32_t rlen = seal_tls13_record(&sess->server_hs, ContentType::Handshake, verify_data, 32, rec);
    sess->records_sealed++;
    ContentType ct = ContentType::Invalid;
    uint32_t plen = unseal_tls13_record(&sess->server_hs, rec, rlen, &ct, plain);
    if (ct != ContentType::Handshake || plen != 32 || crypto_verify32(plain, verify_data) != 0) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::DecryptError));
    }
    sess->records_unsealed++;
    mix_transcript(sess, uint8_t(HandshakeType::Finished), plain, plen);
    sha256_digest_copy(&sess->transcript, sess->transcript_sf_hash);

    // Derive master secret & application traffic secrets
    uint8_t empty_hash[32];
    Sha256Ctx empty_sha;
    sha256_init(&empty_sha);
    sha256_final(&empty_sha, empty_hash);

    uint8_t derived[32], zero_ikm[32] = {0};
    derive_secret(sess->handshake_secret, "derived", empty_hash, derived);
    hkdf_extract(derived, 32, zero_ikm, 32, sess->master_secret);

    derive_secret(sess->master_secret, "c ap traffic", sess->transcript_sf_hash, sess->client_app.secret);
    derive_secret(sess->master_secret, "s ap traffic", sess->transcript_sf_hash, sess->server_app.secret);
    expand_traffic_keys(&sess->client_app);
    expand_traffic_keys(&sess->server_app);

    // Client Finished over client_hs keys
    hkdf_expand_label(sess->client_hs.secret, "finished", nullptr, 0, fin_key, 32);
    hmac_sha256(fin_key, 32, sess->transcript_sf_hash, 32, verify_data);
    rlen = seal_tls13_record(&sess->client_hs, ContentType::Handshake, verify_data, 32, rec);
    sess->records_sealed++;
    plen = unseal_tls13_record(&sess->client_hs, rec, rlen, &ct, plain);
    if (ct != ContentType::Handshake || plen != 32) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::DecryptError));
    }
    sess->records_unsealed++;
    mix_transcript(sess, uint8_t(HandshakeType::Finished), plain, plen);

    uint8_t cf_hash[32];
    sha256_digest_copy(&sess->transcript, cf_hash);
    derive_secret(sess->master_secret, "res master", cf_hash, sess->resumption_master);

    sess->handshake_complete = true;
    sess->digest = XXH64(sess->resumption_master, 32, sess->digest);
    sess->expected_state = ContState::NewTicket;
    return int32_t(ContState::NewTicket);
}

extern "C" int32_t tls_cont_new_ticket(void *ctx_p, void *msg_p) {
    TlsSession *sess = (TlsSession *)ctx_p;
    HandshakeMsg *msg = (HandshakeMsg *)msg_p;
    check_state(sess, ContState::NewTicket);

    SessionTicket *tkt = &sess->issued_ticket;
    tkt->lifetime = 86400u;
    tkt->age_add = 0x5A3C1907u ^ uint32_t(sess->digest);
    memcpy(tkt->nonce, msg->client_random, 8);
    hkdf_expand_label(sess->resumption_master, "resumption", tkt->nonce, 8, tkt->resumption_psk, 32);
    encrypt_session_ticket(sess->stek_key, tkt, tkt->ticket_blob, &tkt->ticket_len);

    uint8_t rec[640], plain[520];
    uint32_t rlen = seal_tls13_record(&sess->server_app, ContentType::Handshake,
                                      tkt->ticket_blob, tkt->ticket_len, rec);
    sess->records_sealed++;
    ContentType ct = ContentType::Invalid;
    uint32_t plen = unseal_tls13_record(&sess->server_app, rec, rlen, &ct, plain);
    if (ct != ContentType::Handshake || plen != tkt->ticket_len) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::DecodeError));
    }
    sess->records_unsealed++;
    sess->digest = XXH64(plain, plen, sess->digest);

    sess->expected_state = ContState::AppData;
    return int32_t(ContState::AppData);
}

extern "C" int32_t tls_cont_app_data(void *ctx_p, void *msg_p) {
    TlsSession *sess = (TlsSession *)ctx_p;
    HandshakeMsg *msg = (HandshakeMsg *)msg_p;
    check_state(sess, ContState::AppData);

    // Seal & unseal bidirectional application records + exercise KeyUpdate
    uint8_t rec[640], plain[520];
    uint32_t rlen = seal_tls13_record(&sess->client_app, ContentType::ApplicationData,
                                      msg->app_plain, msg->app_len, rec);
    sess->records_sealed++;
    ContentType ct = ContentType::Invalid;
    uint32_t plen = unseal_tls13_record(&sess->client_app, rec, rlen, &ct, plain);
    if (ct != ContentType::ApplicationData || plen != msg->app_len) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::DecodeError));
    }
    sess->records_unsealed++;
    sess->digest = XXH64(plain, plen, sess->digest);

    // KeyUpdate rotation
    uint8_t ku_byte = 1;
    rlen = seal_tls13_record(&sess->client_app, ContentType::Handshake, &ku_byte, 1, rec);
    sess->records_sealed++;
    plen = unseal_tls13_record(&sess->client_app, rec, rlen, &ct, plain);
    if (ct == ContentType::Handshake && plen == 1 && plain[0] == 1) {
        update_traffic_secret(&sess->client_app);
        update_traffic_secret(&sess->server_app);
        sess->key_updates++;
    }

    // Post-KeyUpdate encrypted echo on server_app
    rlen = seal_tls13_record(&sess->server_app, ContentType::ApplicationData,
                             msg->app_plain, msg->app_len, rec);
    sess->records_sealed++;
    plen = unseal_tls13_record(&sess->server_app, rec, rlen, &ct, plain);
    if (ct != ContentType::ApplicationData || plen != msg->app_len) {
        tls_throw_fatal_alert(2, int32_t(AlertDesc::BadRecordMac));
    }
    sess->records_unsealed++;
    sess->digest = XXH64(plain, plen, sess->digest);

    sess->expected_state = ContState::Done;
    return int32_t(ContState::Done);
}
