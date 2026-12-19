#include "handshake.h"
#include "extensions.h"
#include "hkdf_sha256.h"
#include "record_layer.h"
#include "glorp_shim.h"
#include "monocypher.h"
#include "monocypher-ed25519.h"
#include <string.h>

/* RFC 8446 §4.1.3 HelloRetryRequest magic random = SHA-256("HelloRetryRequest") */
static const uint8_t HRR_RANDOM[32] = {
    0xcf, 0x21, 0xad, 0x74, 0xe5, 0x9a, 0x61, 0x11,
    0xbe, 0x1d, 0x8c, 0x02, 0x1e, 0x65, 0xb8, 0x91,
    0xc2, 0xa2, 0x11, 0x16, 0x7a, 0xbb, 0x8c, 0x5e,
    0x07, 0x9e, 0x09, 0xe2, 0xc8, 0xa8, 0x33, 0x9c
};

static void fill_deterministic_bytes(uint64_t *rng, uint8_t *dst, size_t len) {
    size_t i = 0;
    while (i < len) {
        uint64_t r = glorp_splitmix64(rng);
        for (int b = 0; b < 8 && i < len; b++, i++) {
            dst[i] = (uint8_t)(r >> (b * 8));
        }
    }
}

void tls_transcript_reset(TlsTranscript *t) {
    t->len = 0;
}

int tls_transcript_append(TlsTranscript *t, const uint8_t *msg, size_t len) {
    if (t->len + len > TLS_TRANSCRIPT_CAP) {
        return -(int)TLS_ALERT_RECORD_OVERFLOW;
    }
    memcpy(t->buf + t->len, msg, len);
    t->len += len;
    return TLS_OK;
}

void tls_transcript_hash(const TlsTranscript *t, uint8_t out[32]) {
    tls_sha256(t->buf, t->len, out);
}

int tls_transcript_apply_hrr_hash(TlsTranscript *t) {
    uint8_t ch1_hash[32];
    tls_sha256(t->buf, t->len, ch1_hash);
    /* RFC 8446 §4.4.1: message_hash(254) | 0x000020 | Hash(ClientHello1) */
    t->buf[0] = TLS_HS_MESSAGE_HASH;
    t->buf[1] = 0;
    t->buf[2] = 0;
    t->buf[3] = 32;
    memcpy(t->buf + 4, ch1_hash, 32u);
    t->len = 36u;
    return TLS_OK;
}

void tls_endpoint_init(TlsEndpoint *ep, bool is_server, uint64_t seed,
                       const uint8_t server_ed25519_seed[32]) {
    memset(ep, 0, sizeof(*ep));
    ep->is_server = is_server;
    ep->state = is_server ? TLS_STATE_SERVER_WAIT_CH : TLS_STATE_START;
    ep->peer_record_limit = 2048u;

    uint64_t rng = seed;
    fill_deterministic_bytes(&rng, ep->client_random, 32u);
    fill_deterministic_bytes(&rng, ep->server_random, 32u);
    fill_deterministic_bytes(&rng, ep->session_id, 32u);
    fill_deterministic_bytes(&rng, ep->x25519_sk, 32u);
    crypto_x25519_public_key(ep->x25519_pk, ep->x25519_sk);

    uint8_t seed_copy[32];
    memcpy(seed_copy, server_ed25519_seed, 32u);
    uint8_t srv_sk[64], srv_pk[32];
    crypto_ed25519_key_pair(srv_sk, srv_pk, seed_copy);
    if (is_server) {
        memcpy(ep->ed25519_sk, srv_sk, 64u);
        memcpy(ep->ed25519_pk, srv_pk, 32u);
    } else {
        memcpy(ep->trusted_server_pk, srv_pk, 32u);
    }
}

static void build_cert_verify_input(const uint8_t transcript_hash[32], uint8_t out[130]) {
    /* RFC 8446 §4.4.3: 64x 0x20 + "TLS 1.3, server CertificateVerify\0" (34 bytes) + hash (32 bytes) */
    memset(out, 0x20, 64u);
    static const char ctx_str[34] = "TLS 1.3, server CertificateVerify";
    memcpy(out + 64u, ctx_str, 34u);
    memcpy(out + 98u, transcript_hash, 32u);
}

int tls_client_build_ch(TlsEndpoint *cli,
                        const char *sni,
                        const char *const *alpn_protos, size_t alpn_count,
                        bool offer_x25519,
                        const uint8_t *cookie, size_t cookie_len,
                        const TlsSessionTicket *psk_ticket,
                        uint8_t *out_wire, size_t out_cap, size_t *out_len) {
    uint8_t hs[2048];
    size_t pos = 4u; /* reserve 4-byte Handshake header */

    /* legacy_version = 0x0303 */
    tls_write_u16(hs + pos, TLS_LEGACY_VERSION); pos += 2u;
    /* random */
    memcpy(hs + pos, cli->client_random, 32u); pos += 32u;
    /* legacy_session_id */
    hs[pos++] = 32u;
    memcpy(hs + pos, cli->session_id, 32u); pos += 32u;
    /* cipher_suites */
    tls_write_u16(hs + pos, 6u); pos += 2u;
    tls_write_u16(hs + pos, TLS_CHACHA20_POLY1305_SHA256); pos += 2u;
    tls_write_u16(hs + pos, TLS_AES_128_GCM_SHA256); pos += 2u;
    tls_write_u16(hs + pos, TLS_AES_256_GCM_SHA384); pos += 2u;
    /* legacy_compression_methods */
    hs[pos++] = 1u;
    hs[pos++] = 0u;

    /* extensions */
    size_t ext_len_pos = pos;
    pos += 2u;
    TlsBufWriter w = { hs, sizeof(hs), pos };

    if (sni && sni[0] != '\0') {
        tls_ext_write_sni(&w, sni);
        size_t sl = strlen(sni);
        if (sl >= sizeof(cli->sni_host)) sl = sizeof(cli->sni_host) - 1u;
        memcpy(cli->sni_host, sni, sl);
        cli->sni_host[sl] = '\0';
    }
    tls_ext_write_supported_versions_ch(&w);
    const uint16_t groups[3] = { TLS_GROUP_X25519, TLS_GROUP_SECP256R1, TLS_GROUP_SECP384R1 };
    tls_ext_write_supported_groups(&w, groups, 3u);
    const uint16_t sigs[3] = { TLS_SIG_ED25519, TLS_SIG_ECDSA_SECP256R1_SHA256, TLS_SIG_RSA_PSS_RSAE_SHA256 };
    tls_ext_write_sig_algs(&w, sigs, 3u);
    if (alpn_protos && alpn_count > 0) {
        tls_ext_write_alpn_list(&w, alpn_protos, alpn_count);
    }
    tls_ext_write_record_size_limit(&w, 2048u);

    TlsKeyShareEntry shares[1];
    if (offer_x25519) {
        shares[0].group = TLS_GROUP_X25519;
        shares[0].key_len = 32u;
        memcpy(shares[0].key, cli->x25519_pk, 32u);
    } else {
        /* Offer secp256r1 first to trigger HelloRetryRequest for x25519 */
        shares[0].group = TLS_GROUP_SECP256R1;
        shares[0].key_len = 33u;
        shares[0].key[0] = 0x02u;
        memcpy(shares[0].key + 1u, cli->x25519_pk, 32u);
    }
    tls_ext_write_key_share_ch(&w, shares, 1u);

    if (cookie && cookie_len > 0) {
        tls_ext_write_cookie(&w, cookie, cookie_len);
    }

    size_t binders_offset = 0;
    if (psk_ticket && psk_ticket->valid) {
        tls_ext_write_psk_modes(&w);
        tls_ext_write_psk_ch(&w, psk_ticket->identity, psk_ticket->identity_len,
                             psk_ticket->ticket_age_add + 420u, &binders_offset);
    }

    size_t ext_total = w.pos - (ext_len_pos + 2u);
    tls_write_u16(hs + ext_len_pos, (uint16_t)ext_total);

    /* Finalize 4-byte Handshake header */
    hs[0] = TLS_HS_CLIENT_HELLO;
    tls_write_u24(hs + 1u, (uint32_t)(w.pos - 4u));

    /* Compute PSK binder over truncated ClientHello (RFC 8446 §4.2.11.2) */
    if (psk_ticket && psk_ticket->valid) {
        tls_ks_init_early(&cli->ks, psk_ticket->psk, 32u);
        uint8_t trunc_hash[32];
        TlsSha256Ctx hctx;
        tls_sha256_init(&hctx);
        if (cli->transcript.len > 0) {
            tls_sha256_update(&hctx, cli->transcript.buf, cli->transcript.len);
        }
        tls_sha256_update(&hctx, hs, binders_offset);
        tls_sha256_final(&hctx, trunc_hash);

        uint8_t binder[32];
        tls_compute_finished_mac(cli->ks.binder_key, trunc_hash, binder);
        /* binders_offset points to uint16 binders_len, then uint8 binder_len(32), then 32-byte binder */
        memcpy(hs + binders_offset + 3u, binder, 32u);
        cli->psk_store = *psk_ticket;
    } else {
        tls_ks_init_early(&cli->ks, NULL, 0);
    }

    int rc = tls_transcript_append(&cli->transcript, hs, w.pos);
    if (rc != TLS_OK) return rc;
    cli->state = TLS_STATE_CLIENT_WAIT_SH;

    return tls_record_write(&cli->tx, TLS_CT_HANDSHAKE, hs, w.pos, 0, out_wire, out_cap, out_len);
}

static int parse_hs_header(const uint8_t *buf, size_t len, uint8_t *type, uint32_t *body_len) {
    if (len < 4u) return -(int)TLS_ALERT_DECODE_ERROR;
    *type = buf[0];
    *body_len = tls_read_u24(buf + 1u);
    if (4u + (size_t)(*body_len) > len) return -(int)TLS_ALERT_DECODE_ERROR;
    return TLS_OK;
}

int tls_server_handle_ch(TlsEndpoint *srv,
                         const uint8_t *in_wire, size_t in_len,
                         const char *const *server_alpn, size_t server_alpn_count,
                         uint8_t *out_wire, size_t out_cap, size_t *out_len,
                         bool *out_sent_hrr) {
    *out_sent_hrr = false;
    *out_len = 0;

    /* Reassemble plaintext handshake record(s) */
    uint8_t hs_buf[4096];
    size_t hs_len = 0;
    size_t off = 0;
    while (off < in_len) {
        size_t consumed = 0, plen = 0;
        uint8_t ct = 0;
        int rc = tls_record_read(&srv->rx, in_wire + off, in_len - off, &consumed,
                                 &ct, hs_buf + hs_len, sizeof(hs_buf) - hs_len, &plen);
        if (rc != TLS_OK) return rc;
        off += consumed;
        if (ct == TLS_CT_CHANGE_CIPHER_SPEC) continue;
        if (ct != TLS_CT_HANDSHAKE) return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
        hs_len += plen;
    }

    uint8_t htype = 0;
    uint32_t body_len = 0;
    int rc = parse_hs_header(hs_buf, hs_len, &htype, &body_len);
    if (rc != TLS_OK) return rc;
    if (htype != TLS_HS_CLIENT_HELLO || 4u + (size_t)body_len != hs_len) {
        return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
    }

    size_t pos = 4u;
    if (pos + 2u + 32u + 1u > hs_len) return -(int)TLS_ALERT_DECODE_ERROR;
    uint16_t legacy_ver = tls_read_u16(hs_buf + pos); pos += 2u;
    if (legacy_ver != TLS_LEGACY_VERSION) return -(int)TLS_ALERT_PROTOCOL_VERSION;
    memcpy(srv->client_random, hs_buf + pos, 32u); pos += 32u;
    uint8_t sid_len = hs_buf[pos++];
    if (sid_len > 32u || pos + sid_len + 2u > hs_len) return -(int)TLS_ALERT_DECODE_ERROR;
    memcpy(srv->session_id, hs_buf + pos, sid_len); pos += sid_len;

    uint16_t cs_len = tls_read_u16(hs_buf + pos); pos += 2u;
    if (cs_len < 2u || (cs_len % 2u) != 0 || pos + cs_len + 1u > hs_len) {
        return -(int)TLS_ALERT_DECODE_ERROR;
    }
    bool found_chacha = false;
    for (size_t i = 0; i < cs_len; i += 2u) {
        if (tls_read_u16(hs_buf + pos + i) == TLS_CHACHA20_POLY1305_SHA256) {
            found_chacha = true;
        }
    }
    if (!found_chacha) return -(int)TLS_ALERT_HANDSHAKE_FAILURE;
    srv->negotiated_cipher = TLS_CHACHA20_POLY1305_SHA256;
    pos += cs_len;

    uint8_t comp_len = hs_buf[pos++];
    if (comp_len != 1u || pos + 1u + 2u > hs_len || hs_buf[pos] != 0u) {
        return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
    }
    pos += comp_len;

    uint16_t ext_len = tls_read_u16(hs_buf + pos); pos += 2u;
    if (pos + ext_len != hs_len) return -(int)TLS_ALERT_DECODE_ERROR;

    TlsExtMap emap;
    rc = tls_ext_map_parse(hs_buf + pos, ext_len, pos, &emap);
    if (rc != TLS_OK) return rc;

    TlsParsedExtensions ext;
    rc = tls_ext_decode_all(&emap, TLS_HS_CLIENT_HELLO, false, &ext);
    if (rc != TLS_OK) return rc;

    if (!ext.has_tls13) return -(int)TLS_ALERT_PROTOCOL_VERSION;
    if (ext.group_count == 0 || ext.sig_alg_count == 0) return -(int)TLS_ALERT_MISSING_EXTENSION;

    if (ext.record_size_limit >= 64u && ext.record_size_limit < srv->peer_record_limit) {
        srv->peer_record_limit = ext.record_size_limit;
    }
    if (ext.sni_len > 0) {
        memcpy(srv->sni_host, ext.sni, ext.sni_len + 1u);
    }

    /* Negotiate ALPN */
    rc = tls_negotiate_alpn(&ext, server_alpn, server_alpn_count,
                            srv->negotiated_alpn, &srv->negotiated_alpn_len);
    if (rc != TLS_OK) return rc;

    /* Check whether client offered an X25519 key_share */
    const TlsKeyShareEntry *x25519_ks = NULL;
    for (uint8_t i = 0; i < ext.key_share_count; i++) {
        if (ext.key_shares[i].group == TLS_GROUP_X25519 && ext.key_shares[i].key_len == 32u) {
            x25519_ks = &ext.key_shares[i];
            break;
        }
    }

    /* If no X25519 key_share, verify client supports X25519 and emit HelloRetryRequest + cookie */
    if (!x25519_ks) {
        if (srv->hrr_performed) return -(int)TLS_ALERT_HANDSHAKE_FAILURE;
        bool supports_x25519 = false;
        for (uint8_t i = 0; i < ext.group_count; i++) {
            if (ext.groups[i] == TLS_GROUP_X25519) supports_x25519 = true;
        }
        if (!supports_x25519) return -(int)TLS_ALERT_HANDSHAKE_FAILURE;

        rc = tls_transcript_append(&srv->transcript, hs_buf, hs_len);
        if (rc != TLS_OK) return rc;
        tls_transcript_apply_hrr_hash(&srv->transcript);

        /* Derive stateless cookie = HMAC(server_ed25519_pk, ch1_message_hash) */
        tls_hmac_sha256(srv->ed25519_pk, 32u, srv->transcript.buf, srv->transcript.len, srv->expected_cookie);
        srv->cookie_len = 32u;

        uint8_t hrr[256];
        size_t p = 4u;
        tls_write_u16(hrr + p, TLS_LEGACY_VERSION); p += 2u;
        memcpy(hrr + p, HRR_RANDOM, 32u); p += 32u;
        hrr[p++] = sid_len;
        memcpy(hrr + p, srv->session_id, sid_len); p += sid_len;
        tls_write_u16(hrr + p, srv->negotiated_cipher); p += 2u;
        hrr[p++] = 0u;
        size_t elp = p; p += 2u;
        TlsBufWriter w = { hrr, sizeof(hrr), p };
        tls_ext_write_supported_versions_sh(&w, TLS_VERSION_1_3);
        tls_ext_write_key_share_hrr(&w, TLS_GROUP_X25519);
        tls_ext_write_cookie(&w, srv->expected_cookie, srv->cookie_len);
        tls_write_u16(hrr + elp, (uint16_t)(w.pos - (elp + 2u)));
        hrr[0] = TLS_HS_SERVER_HELLO;
        tls_write_u24(hrr + 1u, (uint32_t)(w.pos - 4u));

        rc = tls_transcript_append(&srv->transcript, hrr, w.pos);
        if (rc != TLS_OK) return rc;
        srv->hrr_performed = true;
        srv->state = TLS_STATE_SERVER_WAIT_CH2;
        *out_sent_hrr = true;
        return tls_record_write(&srv->tx, TLS_CT_HANDSHAKE, hrr, w.pos, 0, out_wire, out_cap, out_len);
    }

    /* If HRR was previously sent, verify returned cookie */
    if (srv->hrr_performed) {
        if (ext.cookie_len != srv->cookie_len ||
            !tls_ct_equal32_simd(ext.cookie, srv->expected_cookie)) {
            return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
        }
    }

    /* Check PSK resumption binder if offered */
    srv->using_psk = false;
    if (ext.has_psk && ext.has_psk_dhe_ke && srv->psk_store.valid &&
        ext.psk_identity_len == srv->psk_store.identity_len &&
        memcmp(ext.psk_identity, srv->psk_store.identity, ext.psk_identity_len) == 0) {
        tls_ks_init_early(&srv->ks, srv->psk_store.psk, 32u);
        uint8_t trunc_hash[32];
        TlsSha256Ctx hctx;
        tls_sha256_init(&hctx);
        if (srv->transcript.len > 0) {
            tls_sha256_update(&hctx, srv->transcript.buf, srv->transcript.len);
        }
        tls_sha256_update(&hctx, hs_buf, ext.psk_binders_offset_in_msg);
        tls_sha256_final(&hctx, trunc_hash);
        uint8_t expected_binder[32];
        tls_compute_finished_mac(srv->ks.binder_key, trunc_hash, expected_binder);
        if (!tls_ct_equal32_simd(expected_binder, ext.psk_binder)) {
            return -(int)TLS_ALERT_DECRYPT_ERROR;
        }
        srv->using_psk = true;
    } else {
        tls_ks_init_early(&srv->ks, NULL, 0);
    }

    rc = tls_transcript_append(&srv->transcript, hs_buf, hs_len);
    if (rc != TLS_OK) return rc;

    /* Perform real X25519 ECDHE key agreement via Monocypher */
    srv->negotiated_group = TLS_GROUP_X25519;
    memcpy(srv->peer_x25519_pk, x25519_ks->key, 32u);
    uint8_t shared_secret[32];
    crypto_x25519(shared_secret, srv->x25519_sk, srv->peer_x25519_pk);

    /* 1. Build plaintext ServerHello */
    uint8_t sh[256];
    size_t p = 4u;
    tls_write_u16(sh + p, TLS_LEGACY_VERSION); p += 2u;
    memcpy(sh + p, srv->server_random, 32u); p += 32u;
    sh[p++] = sid_len;
    memcpy(sh + p, srv->session_id, sid_len); p += sid_len;
    tls_write_u16(sh + p, srv->negotiated_cipher); p += 2u;
    sh[p++] = 0u;
    size_t elp = p; p += 2u;
    TlsBufWriter w = { sh, sizeof(sh), p };
    tls_ext_write_supported_versions_sh(&w, TLS_VERSION_1_3);
    TlsKeyShareEntry srv_ks = { TLS_GROUP_X25519, 32u, {0} };
    memcpy(srv_ks.key, srv->x25519_pk, 32u);
    tls_ext_write_key_share_sh(&w, &srv_ks);
    if (srv->using_psk) {
        tls_ext_write_psk_sh(&w, 0u);
    }
    tls_write_u16(sh + elp, (uint16_t)(w.pos - (elp + 2u)));
    sh[0] = TLS_HS_SERVER_HELLO;
    tls_write_u24(sh + 1u, (uint32_t)(w.pos - 4u));

    rc = tls_transcript_append(&srv->transcript, sh, w.pos);
    if (rc != TLS_OK) return rc;

    size_t out_pos = 0;
    size_t wrote = 0;
    rc = tls_record_write(&srv->tx, TLS_CT_HANDSHAKE, sh, w.pos, 0,
                          out_wire + out_pos, out_cap - out_pos, &wrote);
    if (rc != TLS_OK) return rc;
    out_pos += wrote;

    /* Derive Handshake Traffic Keys and activate AEAD encryption! */
    uint8_t th_sh[32];
    tls_transcript_hash(&srv->transcript, th_sh);
    tls_ks_derive_handshake(&srv->ks, shared_secret, th_sh);
    tls_traffic_derive_keys(&srv->tx, srv->ks.s_hs_secret);
    tls_traffic_derive_keys(&srv->rx, srv->ks.c_hs_secret);

    /* 2. Build EncryptedExtensions + (Certificate + CertificateVerify if !PSK) + Finished */
    uint8_t enc_flight[1536];
    size_t ef_pos = 0;

    /* EncryptedExtensions */
    {
        size_t start = ef_pos;
        ef_pos += 4u;
        size_t ee_len_pos = ef_pos;
        ef_pos += 2u;
        TlsBufWriter ew = { enc_flight, sizeof(enc_flight), ef_pos };
        if (srv->negotiated_alpn_len > 0) {
            const char *alpn_arr[1] = { srv->negotiated_alpn };
            tls_ext_write_alpn_list(&ew, alpn_arr, 1u);
        }
        tls_ext_write_record_size_limit(&ew, 2048u);
        tls_write_u16(enc_flight + ee_len_pos, (uint16_t)(ew.pos - (ee_len_pos + 2u)));
        enc_flight[start] = TLS_HS_ENCRYPTED_EXTENSIONS;
        tls_write_u24(enc_flight + start + 1u, (uint32_t)(ew.pos - start - 4u));
        rc = tls_transcript_append(&srv->transcript, enc_flight + start, ew.pos - start);
        if (rc != TLS_OK) return rc;
        ef_pos = ew.pos;
    }

    if (!srv->using_psk) {
        /* Certificate (raw Ed25519 SPKI-style cert carrying server's 32-byte pubkey + subject metadata) */
        size_t cstart = ef_pos;
        uint8_t cert_der[64];
        memcpy(cert_der, "GLORP-TLS13-CERT-ED25519:", 25u);
        memset(cert_der + 25u, 0, 7u);
        memcpy(cert_der + 32u, srv->ed25519_pk, 32u);

        ef_pos += 4u;
        enc_flight[ef_pos++] = 0u; /* certificate_request_context len */
        size_t entry_len = 3u + sizeof(cert_der) + 2u;
        tls_write_u24(enc_flight + ef_pos, (uint32_t)entry_len); ef_pos += 3u;
        tls_write_u24(enc_flight + ef_pos, (uint32_t)sizeof(cert_der)); ef_pos += 3u;
        memcpy(enc_flight + ef_pos, cert_der, sizeof(cert_der)); ef_pos += sizeof(cert_der);
        tls_write_u16(enc_flight + ef_pos, 0u); ef_pos += 2u; /* cert extensions */
        enc_flight[cstart] = TLS_HS_CERTIFICATE;
        tls_write_u24(enc_flight + cstart + 1u, (uint32_t)(ef_pos - cstart - 4u));
        rc = tls_transcript_append(&srv->transcript, enc_flight + cstart, ef_pos - cstart);
        if (rc != TLS_OK) return rc;

        /* CertificateVerify (real Ed25519 signature via Monocypher!) */
        uint8_t th_cert[32];
        tls_transcript_hash(&srv->transcript, th_cert);
        uint8_t cv_input[130];
        build_cert_verify_input(th_cert, cv_input);
        uint8_t sig[64];
        crypto_ed25519_sign(sig, srv->ed25519_sk, cv_input, sizeof(cv_input));

        size_t cvstart = ef_pos;
        ef_pos += 4u;
        tls_write_u16(enc_flight + ef_pos, TLS_SIG_ED25519); ef_pos += 2u;
        tls_write_u16(enc_flight + ef_pos, 64u); ef_pos += 2u;
        memcpy(enc_flight + ef_pos, sig, 64u); ef_pos += 64u;
        enc_flight[cvstart] = TLS_HS_CERTIFICATE_VERIFY;
        tls_write_u24(enc_flight + cvstart + 1u, (uint32_t)(ef_pos - cvstart - 4u));
        rc = tls_transcript_append(&srv->transcript, enc_flight + cvstart, ef_pos - cvstart);
        if (rc != TLS_OK) return rc;
    }

    /* Server Finished */
    {
        uint8_t th_sf_in[32];
        tls_transcript_hash(&srv->transcript, th_sf_in);
        uint8_t verify_data[32];
        tls_compute_finished_mac(srv->ks.s_hs_secret, th_sf_in, verify_data);

        size_t fstart = ef_pos;
        enc_flight[ef_pos++] = TLS_HS_FINISHED;
        tls_write_u24(enc_flight + ef_pos, 32u); ef_pos += 3u;
        memcpy(enc_flight + ef_pos, verify_data, 32u); ef_pos += 32u;
        rc = tls_transcript_append(&srv->transcript, enc_flight + fstart, ef_pos - fstart);
        if (rc != TLS_OK) return rc;
    }

    /* Encrypt server handshake flight into fragmented records (exercises record reassembly + SIMD unpadding) */
    wrote = 0;
    rc = tls_record_write_fragmented(&srv->tx, TLS_CT_HANDSHAKE, enc_flight, ef_pos,
                                     128u, 11u, out_wire + out_pos, out_cap - out_pos, &wrote);
    if (rc != TLS_OK) return rc;
    out_pos += wrote;

    /* Derive Application Traffic Keys; server tx switches immediately to s_app_secret */
    uint8_t th_sf[32];
    tls_transcript_hash(&srv->transcript, th_sf);
    tls_ks_derive_application(&srv->ks, th_sf);
    tls_traffic_derive_keys(&srv->tx, srv->ks.s_app_secret);

    srv->state = TLS_STATE_SERVER_WAIT_FINISHED;
    *out_len = out_pos;
    return TLS_OK;
}

int tls_client_handle_server_flight(TlsEndpoint *cli,
                                    const uint8_t *in_wire, size_t in_len,
                                    uint8_t *out_wire, size_t out_cap, size_t *out_len,
                                    bool *out_got_hrr,
                                    uint8_t out_hrr_cookie[48], size_t *out_hrr_cookie_len) {
    *out_got_hrr = false;
    *out_len = 0;
    *out_hrr_cookie_len = 0;

    size_t off = 0;
    uint8_t hs_stream[4096];
    size_t hs_len = 0;
    size_t hs_pos = 0;

    /* Step 1: Read plaintext ServerHello / HelloRetryRequest */
    {
        size_t consumed = 0, plen = 0;
        uint8_t ct = 0;
        int rc = tls_record_read(&cli->rx, in_wire + off, in_len - off, &consumed,
                                 &ct, hs_stream, sizeof(hs_stream), &plen);
        if (rc != TLS_OK) return rc;
        off += consumed;
        if (ct != TLS_CT_HANDSHAKE) return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
        hs_len = plen;
    }

    uint8_t htype = 0;
    uint32_t body_len = 0;
    int rc = parse_hs_header(hs_stream, hs_len, &htype, &body_len);
    if (rc != TLS_OK) return rc;
    if (htype != TLS_HS_SERVER_HELLO || 4u + (size_t)body_len != hs_len) {
        return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
    }

    size_t p = 4u;
    if (p + 2u + 32u + 1u > hs_len) return -(int)TLS_ALERT_DECODE_ERROR;
    uint16_t legacy_ver = tls_read_u16(hs_stream + p); p += 2u;
    if (legacy_ver != TLS_LEGACY_VERSION) return -(int)TLS_ALERT_PROTOCOL_VERSION;
    memcpy(cli->server_random, hs_stream + p, 32u); p += 32u;
    bool is_hrr = tls_ct_equal32_simd(cli->server_random, HRR_RANDOM);

    uint8_t sid_len = hs_stream[p++];
    if (sid_len > 32u || p + sid_len + 5u > hs_len) return -(int)TLS_ALERT_DECODE_ERROR;
    if (memcmp(hs_stream + p, cli->session_id, sid_len) != 0) {
        return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
    }
    p += sid_len;
    cli->negotiated_cipher = tls_read_u16(hs_stream + p); p += 2u;
    if (hs_stream[p++] != 0u) return -(int)TLS_ALERT_ILLEGAL_PARAMETER;

    uint16_t ext_len = tls_read_u16(hs_stream + p); p += 2u;
    if (p + ext_len != hs_len) return -(int)TLS_ALERT_DECODE_ERROR;

    TlsExtMap emap;
    rc = tls_ext_map_parse(hs_stream + p, ext_len, p, &emap);
    if (rc != TLS_OK) return rc;

    TlsParsedExtensions ext;
    rc = tls_ext_decode_all(&emap, TLS_HS_SERVER_HELLO, is_hrr, &ext);
    if (rc != TLS_OK) return rc;
    if (!ext.has_tls13) return -(int)TLS_ALERT_PROTOCOL_VERSION;

    if (is_hrr) {
        if (cli->hrr_performed || ext.hrr_selected_group != TLS_GROUP_X25519) {
            return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
        }
        tls_transcript_apply_hrr_hash(&cli->transcript);
        rc = tls_transcript_append(&cli->transcript, hs_stream, hs_len);
        if (rc != TLS_OK) return rc;
        cli->hrr_performed = true;
        *out_got_hrr = true;
        if (ext.cookie_len > 0) {
            memcpy(out_hrr_cookie, ext.cookie, ext.cookie_len);
            *out_hrr_cookie_len = ext.cookie_len;
        }
        return TLS_OK;
    }

    if (ext.key_share_count != 1 || ext.key_shares[0].group != TLS_GROUP_X25519 ||
        ext.key_shares[0].key_len != 32u) {
        return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
    }
    cli->negotiated_group = TLS_GROUP_X25519;
    cli->using_psk = ext.has_psk;
    memcpy(cli->peer_x25519_pk, ext.key_shares[0].key, 32u);

    rc = tls_transcript_append(&cli->transcript, hs_stream, hs_len);
    if (rc != TLS_OK) return rc;

    /* Derive handshake keys on client side */
    uint8_t shared_secret[32];
    crypto_x25519(shared_secret, cli->x25519_sk, cli->peer_x25519_pk);
    uint8_t th_sh[32];
    tls_transcript_hash(&cli->transcript, th_sh);
    tls_ks_derive_handshake(&cli->ks, shared_secret, th_sh);
    tls_traffic_derive_keys(&cli->rx, cli->ks.s_hs_secret);
    tls_traffic_derive_keys(&cli->tx, cli->ks.c_hs_secret);

    /* Step 2: Decrypt and reassemble remaining server handshake records */
    hs_len = 0;
    while (off < in_len) {
        size_t consumed = 0, plen = 0;
        uint8_t ct = 0;
        rc = tls_record_read(&cli->rx, in_wire + off, in_len - off, &consumed,
                             &ct, hs_stream + hs_len, sizeof(hs_stream) - hs_len, &plen);
        if (rc != TLS_OK) return rc;
        off += consumed;
        if (ct == TLS_CT_CHANGE_CIPHER_SPEC) continue;
        if (ct != TLS_CT_HANDSHAKE) return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
        hs_len += plen;
    }

    /* Step 3: Walk handshake state machine: EE -> [Cert -> CertVerify] -> Finished */
    cli->state = TLS_STATE_CLIENT_WAIT_EE;
    uint8_t server_cert_pk[32];
    memset(server_cert_pk, 0, sizeof(server_cert_pk));

    while (hs_pos < hs_len) {
        rc = parse_hs_header(hs_stream + hs_pos, hs_len - hs_pos, &htype, &body_len);
        if (rc != TLS_OK) return rc;
        const uint8_t *msg = hs_stream + hs_pos;
        size_t msg_len = 4u + (size_t)body_len;

        if (cli->state == TLS_STATE_CLIENT_WAIT_EE) {
            if (htype != TLS_HS_ENCRYPTED_EXTENSIONS) return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
            if (body_len < 2u) return -(int)TLS_ALERT_DECODE_ERROR;
            uint16_t ee_len = tls_read_u16(msg + 4u);
            if ((size_t)ee_len + 2u != body_len) return -(int)TLS_ALERT_DECODE_ERROR;
            TlsExtMap ee_map;
            rc = tls_ext_map_parse(msg + 6u, ee_len, 6u, &ee_map);
            if (rc != TLS_OK) return rc;
            TlsParsedExtensions ee_ext;
            rc = tls_ext_decode_all(&ee_map, TLS_HS_ENCRYPTED_EXTENSIONS, false, &ee_ext);
            if (rc != TLS_OK) return rc;
            if (ee_ext.alpn_count == 1) {
                memcpy(cli->negotiated_alpn, ee_ext.alpn[0], ee_ext.alpn_lens[0] + 1u);
                cli->negotiated_alpn_len = ee_ext.alpn_lens[0];
            }
            if (ee_ext.record_size_limit >= 64u) {
                cli->peer_record_limit = ee_ext.record_size_limit;
            }
            rc = tls_transcript_append(&cli->transcript, msg, msg_len);
            if (rc != TLS_OK) return rc;
            cli->state = cli->using_psk ? TLS_STATE_CLIENT_WAIT_FINISHED : TLS_STATE_CLIENT_WAIT_CERT;
        } else if (cli->state == TLS_STATE_CLIENT_WAIT_CERT) {
            if (htype != TLS_HS_CERTIFICATE) return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
            if (body_len < 1u + 3u + 3u + 64u + 2u) return -(int)TLS_ALERT_DECODE_ERROR;
            const uint8_t *cert_der = msg + 4u + 1u + 3u + 3u;
            memcpy(server_cert_pk, cert_der + 32u, 32u);
            if (!tls_ct_equal32_simd(server_cert_pk, cli->trusted_server_pk)) {
                return -(int)TLS_ALERT_DECRYPT_ERROR;
            }
            rc = tls_transcript_append(&cli->transcript, msg, msg_len);
            if (rc != TLS_OK) return rc;
            cli->state = TLS_STATE_CLIENT_WAIT_CV;
        } else if (cli->state == TLS_STATE_CLIENT_WAIT_CV) {
            if (htype != TLS_HS_CERTIFICATE_VERIFY) return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
            if (body_len != 68u) return -(int)TLS_ALERT_DECODE_ERROR;
            uint16_t sig_alg = tls_read_u16(msg + 4u);
            uint16_t sig_len = tls_read_u16(msg + 6u);
            if (sig_alg != TLS_SIG_ED25519 || sig_len != 64u) return -(int)TLS_ALERT_ILLEGAL_PARAMETER;

            uint8_t th_cert[32];
            tls_transcript_hash(&cli->transcript, th_cert);
            uint8_t cv_input[130];
            build_cert_verify_input(th_cert, cv_input);
            if (crypto_ed25519_check(msg + 8u, server_cert_pk, cv_input, sizeof(cv_input)) != 0) {
                return -(int)TLS_ALERT_DECRYPT_ERROR;
            }
            rc = tls_transcript_append(&cli->transcript, msg, msg_len);
            if (rc != TLS_OK) return rc;
            cli->state = TLS_STATE_CLIENT_WAIT_FINISHED;
        } else if (cli->state == TLS_STATE_CLIENT_WAIT_FINISHED) {
            if (htype != TLS_HS_FINISHED || body_len != 32u) return -(int)TLS_ALERT_DECODE_ERROR;
            uint8_t th_sf_in[32];
            tls_transcript_hash(&cli->transcript, th_sf_in);
            uint8_t expected[32];
            tls_compute_finished_mac(cli->ks.s_hs_secret, th_sf_in, expected);
            if (!tls_ct_equal32_simd(expected, msg + 4u)) {
                return -(int)TLS_ALERT_DECRYPT_ERROR;
            }
            rc = tls_transcript_append(&cli->transcript, msg, msg_len);
            if (rc != TLS_OK) return rc;
            cli->state = TLS_STATE_CONNECTED;
        } else {
            return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
        }
        hs_pos += msg_len;
    }

    if (cli->state != TLS_STATE_CONNECTED) {
        return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
    }

    /* Derive Application Keys (switch rx now; send Client Finished under c_hs_secret, then switch tx) */
    uint8_t th_sf[32];
    tls_transcript_hash(&cli->transcript, th_sf);
    tls_ks_derive_application(&cli->ks, th_sf);

    uint8_t cf_msg[36];
    uint8_t cf_mac[32];
    tls_compute_finished_mac(cli->ks.c_hs_secret, th_sf, cf_mac);
    cf_msg[0] = TLS_HS_FINISHED;
    tls_write_u24(cf_msg + 1u, 32u);
    memcpy(cf_msg + 4u, cf_mac, 32u);

    rc = tls_record_write(&cli->tx, TLS_CT_HANDSHAKE, cf_msg, sizeof(cf_msg), 7u,
                          out_wire, out_cap, out_len);
    if (rc != TLS_OK) return rc;

    rc = tls_transcript_append(&cli->transcript, cf_msg, sizeof(cf_msg));
    if (rc != TLS_OK) return rc;

    uint8_t th_cf[32];
    tls_transcript_hash(&cli->transcript, th_cf);
    tls_ks_derive_resumption(&cli->ks, th_cf);

    tls_traffic_derive_keys(&cli->rx, cli->ks.s_app_secret);
    tls_traffic_derive_keys(&cli->tx, cli->ks.c_app_secret);
    return TLS_OK;
}

int tls_server_handle_client_finished(TlsEndpoint *srv,
                                      const uint8_t *in_wire, size_t in_len,
                                      uint8_t *out_nst_wire, size_t out_cap, size_t *out_nst_len) {
    *out_nst_len = 0;
    if (srv->state != TLS_STATE_SERVER_WAIT_FINISHED) {
        return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
    }
    uint8_t plain[256];
    size_t consumed = 0, plen = 0;
    uint8_t ct = 0;
    int rc = tls_record_read(&srv->rx, in_wire, in_len, &consumed, &ct, plain, sizeof(plain), &plen);
    if (rc != TLS_OK) return rc;
    if (ct != TLS_CT_HANDSHAKE) return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;

    uint8_t htype = 0;
    uint32_t body_len = 0;
    rc = parse_hs_header(plain, plen, &htype, &body_len);
    if (rc != TLS_OK) return rc;
    if (htype != TLS_HS_FINISHED || body_len != 32u) return -(int)TLS_ALERT_DECODE_ERROR;

    uint8_t th_sf[32];
    tls_transcript_hash(&srv->transcript, th_sf);
    uint8_t expected[32];
    tls_compute_finished_mac(srv->ks.c_hs_secret, th_sf, expected);
    if (!tls_ct_equal32_simd(expected, plain + 4u)) {
        return -(int)TLS_ALERT_DECRYPT_ERROR;
    }

    rc = tls_transcript_append(&srv->transcript, plain, 36u);
    if (rc != TLS_OK) return rc;
    uint8_t th_cf[32];
    tls_transcript_hash(&srv->transcript, th_cf);
    tls_ks_derive_resumption(&srv->ks, th_cf);

    tls_traffic_derive_keys(&srv->rx, srv->ks.c_app_secret);
    srv->state = TLS_STATE_CONNECTED;

    /* Emit RFC 8446 §4.6.1 NewSessionTicket for PSK resumption */
    if (out_nst_wire && out_cap >= 160u) {
        uint8_t nonce[8] = { 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07 };
        uint8_t psk[32];
        tls_hkdf_expand_label(srv->ks.resumption_secret, "resumption", nonce, sizeof(nonce), psk, 32u);

        uint8_t ticket_id[32];
        tls_hmac_sha256(srv->ed25519_pk, 32u, psk, 32u, ticket_id);

        srv->psk_store.valid = true;
        srv->psk_store.identity_len = 32u;
        memcpy(srv->psk_store.identity, ticket_id, 32u);
        memcpy(srv->psk_store.psk, psk, 32u);
        srv->psk_store.ticket_age_add = 0x12345678u;

        uint8_t nst[128];
        size_t pos = 4u;
        tls_write_u32(nst + pos, 86400u); pos += 4u; /* ticket_lifetime */
        tls_write_u32(nst + pos, srv->psk_store.ticket_age_add); pos += 4u;
        nst[pos++] = sizeof(nonce);
        memcpy(nst + pos, nonce, sizeof(nonce)); pos += sizeof(nonce);
        tls_write_u16(nst + pos, 32u); pos += 2u;
        memcpy(nst + pos, ticket_id, 32u); pos += 32u;
        tls_write_u16(nst + pos, 0u); pos += 2u; /* extensions */
        nst[0] = TLS_HS_NEW_SESSION_TICKET;
        tls_write_u24(nst + 1u, (uint32_t)(pos - 4u));

        rc = tls_record_write(&srv->tx, TLS_CT_HANDSHAKE, nst, pos, 5u,
                              out_nst_wire, out_cap, out_nst_len);
        if (rc != TLS_OK) return rc;
    }
    return TLS_OK;
}

int tls_send_key_update(TlsEndpoint *ep, bool request_peer_update,
                        uint8_t *out_wire, size_t out_cap, size_t *out_len) {
    uint8_t ku[5];
    ku[0] = TLS_HS_KEY_UPDATE;
    tls_write_u24(ku + 1u, 1u);
    ku[4] = request_peer_update ? 1u : 0u;
    int rc = tls_record_write(&ep->tx, TLS_CT_HANDSHAKE, ku, sizeof(ku), 3u,
                              out_wire, out_cap, out_len);
    if (rc != TLS_OK) return rc;
    /* RFC 8446 §4.6.3: sender updates its own sending traffic keys immediately after sending KeyUpdate */
    tls_traffic_key_update(&ep->tx);
    return TLS_OK;
}

int tls_send_close_notify(TlsEndpoint *ep,
                          uint8_t *out_wire, size_t out_cap, size_t *out_len) {
    uint8_t alert[2] = { 1u, TLS_ALERT_CLOSE_NOTIFY };
    ep->state = TLS_STATE_CLOSED;
    return tls_record_write(&ep->tx, TLS_CT_ALERT, alert, 2u, 0, out_wire, out_cap, out_len);
}

int tls_recv_post_handshake(TlsEndpoint *ep,
                            const uint8_t *in_wire, size_t in_len,
                            uint8_t *out_app_buf, size_t app_cap, size_t *out_app_len,
                            uint32_t *out_key_updates, uint32_t *out_tickets,
                            bool *out_close_notify) {
    *out_app_len = 0;
    *out_key_updates = 0;
    *out_tickets = 0;
    *out_close_notify = false;

    size_t off = 0;
    uint8_t rec_plain[TLS_MAX_PLAINTEXT_LEN];
    while (off < in_len) {
        size_t consumed = 0, plen = 0;
        uint8_t ct = 0;
        int rc = tls_record_read(&ep->rx, in_wire + off, in_len - off, &consumed,
                                 &ct, rec_plain, sizeof(rec_plain), &plen);
        if (rc != TLS_OK) return rc;
        off += consumed;

        if (ct == TLS_CT_APPLICATION_DATA) {
            if (*out_app_len + plen > app_cap) return -(int)TLS_ALERT_RECORD_OVERFLOW;
            memcpy(out_app_buf + *out_app_len, rec_plain, plen);
            *out_app_len += plen;
        } else if (ct == TLS_CT_HANDSHAKE) {
            uint8_t htype = 0;
            uint32_t body_len = 0;
            rc = parse_hs_header(rec_plain, plen, &htype, &body_len);
            if (rc != TLS_OK) return rc;
            if (htype == TLS_HS_KEY_UPDATE && body_len == 1u) {
                if (rec_plain[4] > 1u) return -(int)TLS_ALERT_ILLEGAL_PARAMETER;
                tls_traffic_key_update(&ep->rx);
                (*out_key_updates)++;
            } else if (htype == TLS_HS_NEW_SESSION_TICKET && body_len >= 13u) {
                uint32_t age_add = tls_read_u32(rec_plain + 8u);
                uint8_t nlen = rec_plain[12u];
                if (13u + (size_t)nlen + 2u > 4u + (size_t)body_len) {
                    return -(int)TLS_ALERT_DECODE_ERROR;
                }
                const uint8_t *nonce = rec_plain + 13u;
                uint16_t tlen = tls_read_u16(rec_plain + 13u + nlen);
                if (tlen == 0 || tlen > sizeof(ep->received_ticket.identity) ||
                    15u + (size_t)nlen + (size_t)tlen > 4u + (size_t)body_len) {
                    return -(int)TLS_ALERT_DECODE_ERROR;
                }
                ep->received_ticket.valid = true;
                ep->received_ticket.identity_len = tlen;
                ep->received_ticket.ticket_age_add = age_add;
                memcpy(ep->received_ticket.identity, rec_plain + 15u + nlen, tlen);
                tls_hkdf_expand_label(ep->ks.resumption_secret, "resumption",
                                      nonce, nlen, ep->received_ticket.psk, 32u);
                (*out_tickets)++;
            } else {
                return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
            }
        } else if (ct == TLS_CT_ALERT && plen == 2u) {
            if (rec_plain[1] == TLS_ALERT_CLOSE_NOTIFY) {
                *out_close_notify = true;
                ep->state = TLS_STATE_CLOSED;
            } else {
                return -(int)rec_plain[1];
            }
        } else {
            return -(int)TLS_ALERT_UNEXPECTED_MESSAGE;
        }
    }
    return TLS_OK;
}
