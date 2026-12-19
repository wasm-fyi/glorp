#include "odoh.h"
#include "glorp_shim.h"
#include "monocypher.h"
#define XXH_INLINE_ALL
#include "xxhash.h"
#include <string.h>

static inline uint16_t rd_u16_be(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
}

static inline void wr_u16_be(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xFFu);
}

static void derive_hpke_key_nonce(
    const uint8_t shared[32],
    const uint8_t enc[32],
    const uint8_t pk_r[32],
    const char *label,
    uint8_t out_key[32],
    uint8_t out_nonce[12]
) {
    uint8_t prk[32];
    crypto_blake2b_ctx ctx;
    crypto_blake2b_init(&ctx, 32);
    crypto_blake2b_update(&ctx, (const uint8_t *)"odoh v1.0 ", 10);
    crypto_blake2b_update(&ctx, shared, 32);
    crypto_blake2b_update(&ctx, enc, 32);
    crypto_blake2b_update(&ctx, pk_r, 32);
    crypto_blake2b_final(&ctx, prk);

    uint8_t okm[44];
    crypto_blake2b_init(&ctx, 44);
    crypto_blake2b_update(&ctx, prk, 32);
    crypto_blake2b_update(&ctx, (const uint8_t *)label, strlen(label));
    crypto_blake2b_final(&ctx, okm);

    memcpy(out_key, okm, 32);
    memcpy(out_nonce, okm + 32, 12);
}

void odoh_context_init(OdohContext *ctx, uint64_t seed) {
    memset(ctx, 0, sizeof(*ctx));
    uint64_t rng = seed;
    for (int k = 0; k < 4; k++) {
        OdohTargetConfig *c = &ctx->configs[k];
        c->version = ODOH_VERSION;
        c->kem_id = ODOH_KEM_X25519;
        c->kdf_id = ODOH_KDF_SHA256;
        c->aead_id = ODOH_AEAD_CHACHA;
        for (int i = 0; i < 4; i++) {
            uint64_t v = glorp_splitmix64(&rng);
            memcpy(c->sk_target + i * 8, &v, 8);
        }
        crypto_x25519_public_key(c->pk_target, c->sk_target);

        /* RFC 9230 key_id = Hash(ObliviousDoHConfigContents) */
        uint8_t contents[40];
        wr_u16_be(contents + 0, c->kem_id);
        wr_u16_be(contents + 2, c->kdf_id);
        wr_u16_be(contents + 4, c->aead_id);
        wr_u16_be(contents + 6, 32);
        memcpy(contents + 8, c->pk_target, 32);
        crypto_blake2b(c->key_id, ODOH_KEY_ID_LEN, contents, sizeof(contents));
    }
}

static int nonce_cache_check_and_insert(OdohNonceCache *cache, const uint8_t *enc, const uint8_t *key_id) {
    uint8_t buf[64];
    memcpy(buf, enc, 32);
    memcpy(buf + 32, key_id, 32);
    uint64_t tag = XXH64(buf, sizeof(buf), 0x0D04CACE12345678ULL);
    if (tag == 0) tag = 1;

    uint32_t limit = cache->count < ODOH_NONCE_CACHE ? cache->count : ODOH_NONCE_CACHE;
    for (uint32_t i = 0; i < limit; i++) {
        if (cache->tags[i] == tag) {
            return -1; /* replay detected */
        }
    }
    cache->tags[cache->head] = tag;
    cache->head = (cache->head + 1u) % ODOH_NONCE_CACHE;
    if (cache->count < ODOH_NONCE_CACHE) {
        cache->count++;
    }
    return 0;
}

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
) {
    size_t pt_len = 2 + dns_len + 2 + pad_len;
    size_t enc_msg_len = 32 + pt_len + 16; /* enc[32] + ct + mac[16] */
    size_t total = 1 + 2 + ODOH_KEY_ID_LEN + 2 + enc_msg_len;
    if (total > wire_cap) return 0;

    uint8_t enc_pk[32];
    uint8_t shared[32];
    crypto_x25519_public_key(enc_pk, ephem_sk);
    crypto_x25519(shared, ephem_sk, cfg->pk_target);

    uint8_t key[32], nonce[12];
    derive_hpke_key_nonce(shared, enc_pk, cfg->pk_target, "key", key, nonce);
    memcpy(out_secret_key, shared, 32);
    memcpy(out_enc_nonce, enc_pk, 32);

    /* ObliviousDoHMessage header: type(1) || key_id_len(2) || key_id(32) || enc_len(2) */
    wire_out[0] = ODOH_MSG_QUERY;
    wr_u16_be(wire_out + 1, ODOH_KEY_ID_LEN);
    memcpy(wire_out + 3, cfg->key_id, ODOH_KEY_ID_LEN);
    wr_u16_be(wire_out + 3 + ODOH_KEY_ID_LEN, (uint16_t)enc_msg_len);

    uint8_t *enc_msg = wire_out + 1 + 2 + ODOH_KEY_ID_LEN + 2;
    memcpy(enc_msg, enc_pk, 32);

    uint8_t pt[256];
    if (pt_len > sizeof(pt)) return 0;
    wr_u16_be(pt, (uint16_t)dns_len);
    memcpy(pt + 2, dns_query, dns_len);
    wr_u16_be(pt + 2 + dns_len, (uint16_t)pad_len);
    if (pad_len > 0) memset(pt + 4 + dns_len, 0, pad_len);

    /* AAD = type(1) || key_id_len(2) || key_id(32) */
    uint8_t *ct = enc_msg + 32;
    uint8_t *mac = ct + pt_len;
    uint8_t n24[24];
    memset(n24, 0, sizeof(n24));
    memcpy(n24, nonce, 12);
    crypto_aead_lock(ct, mac, key, n24, wire_out, 1 + 2 + ODOH_KEY_ID_LEN, pt, pt_len);

    return total;
}

static size_t build_dns_query_packet(uint8_t *buf, uint16_t qid, int variant) {
    static const char *names[4] = {
        "api.cloudflare.com",
        "resolver.dnscrypt.info",
        "edge.wasm-fyi.org",
        "relay.odoh.example"
    };
    const char *name = names[variant & 3];
    memset(buf, 0, 12);
    wr_u16_be(buf, qid);
    wr_u16_be(buf + 2, 0x0100u); /* RD=1 */
    wr_u16_be(buf + 4, 1);       /* QDCOUNT=1 */

    size_t pos = 12;
    const char *p = name;
    while (*p) {
        const char *dot = p;
        while (*dot && *dot != '.') dot++;
        size_t l = (size_t)(dot - p);
        buf[pos++] = (uint8_t)l;
        memcpy(buf + pos, p, l);
        pos += l;
        p = (*dot == '.') ? dot + 1 : dot;
    }
    buf[pos++] = 0;
    wr_u16_be(buf + pos, (variant & 1) ? 28u : 1u); /* AAAA or A */
    wr_u16_be(buf + pos + 2, 1u); /* IN */
    return pos + 4;
}

uint64_t odoh_process_c(uint32_t ctx_ptr, int32_t idx, uint32_t status_ptr) {
    OdohContext *ctx = (OdohContext *)(uintptr_t)ctx_ptr;
    int32_t *out_status = (int32_t *)(uintptr_t)status_ptr;

    const OdohTargetConfig *cfg = &ctx->configs[idx & 3];
    uint8_t ephem_sk[32];
    uint64_t s = 0x51A2B3C4D5E6F701ULL ^ ((uint64_t)(uint32_t)idx * 0x9E3779B97F4A7C15ULL);
    /* For replay negative test (idx % 11 == 5), reuse previous ephemeral key */
    if ((idx % 11) == 5 && idx > 0) {
        s = 0x51A2B3C4D5E6F701ULL ^ ((uint64_t)(uint32_t)(idx - 1) * 0x9E3779B97F4A7C15ULL);
    }
    for (int i = 0; i < 4; i++) {
        uint64_t v = glorp_splitmix64(&s);
        memcpy(ephem_sk + i * 8, &v, 8);
    }

    uint8_t dns_q[128];
    size_t qlen = build_dns_query_packet(dns_q, (uint16_t)(0x1000u + idx), idx);

    uint8_t wire_q[384];
    uint8_t client_shared[32], client_enc[32];
    size_t wire_len = odoh_client_seal_query(
        cfg, ephem_sk, dns_q, qlen, (size_t)((idx & 3) * 4 + 2),
        wire_q, sizeof(wire_q), client_shared, client_enc
    );
    if (wire_len == 0) odoh_throw_fault(-201);

    /* Inject negative test faults cleanly to exercise Wasm 3.0 exceptions */
    int fault_mode = idx % 11;
    if (fault_mode == 3) {
        wire_q[5] ^= 0xFFu; /* Corrupt key_id */
    } else if (fault_mode == 7) {
        wire_q[wire_len - 3] ^= 0x5Au; /* Corrupt AEAD tag */
    } else if (fault_mode == 9) {
        wire_q[0] = 0x7Fu; /* Invalid message type */
    }

    /* --- Relay Proxy validation --- */
    if (wire_len < 5 + ODOH_KEY_ID_LEN + 48) odoh_throw_fault(-201);
    if (wire_q[0] != ODOH_MSG_QUERY) odoh_throw_fault(-201);
    uint16_t kid_len = rd_u16_be(wire_q + 1);
    if (kid_len != ODOH_KEY_ID_LEN) odoh_throw_fault(-201);
    const uint8_t *msg_kid = wire_q + 3;
    uint16_t enc_len = rd_u16_be(wire_q + 3 + kid_len);
    if ((size_t)(5 + kid_len + enc_len) != wire_len || enc_len < 48) {
        odoh_throw_fault(-201);
    }

    /* --- Target server lookup by key_id --- */
    const OdohTargetConfig *matched = NULL;
    for (int k = 0; k < 4; k++) {
        if (memcmp(ctx->configs[k].key_id, msg_kid, ODOH_KEY_ID_LEN) == 0) {
            matched = &ctx->configs[k];
            break;
        }
    }
    if (!matched) odoh_throw_fault(-202);

    const uint8_t *enc_msg = wire_q + 5 + kid_len;
    const uint8_t *enc_pk = enc_msg;
    if (nonce_cache_check_and_insert(&ctx->nonce_cache, enc_pk, msg_kid) != 0) {
        odoh_throw_fault(-203);
    }

    /* --- Target HPKE decapsulation & AEAD unlock --- */
    uint8_t srv_shared[32], q_key[32], q_nonce[12];
    crypto_x25519(srv_shared, matched->sk_target, enc_pk);
    derive_hpke_key_nonce(srv_shared, enc_pk, matched->pk_target, "key", q_key, q_nonce);

    size_t ct_len = (size_t)enc_len - 32u - 16u;
    const uint8_t *ct = enc_msg + 32;
    const uint8_t *mac = ct + ct_len;
    uint8_t n24[24];
    memset(n24, 0, sizeof(n24));
    memcpy(n24, q_nonce, 12);

    uint8_t pt[256];
    if (ct_len > sizeof(pt)) odoh_throw_fault(-201);
    if (crypto_aead_unlock(pt, mac, q_key, n24, wire_q, 1 + 2 + ODOH_KEY_ID_LEN, ct, ct_len) != 0) {
        odoh_throw_fault(-204);
    }

    uint16_t inner_dns_len = rd_u16_be(pt);
    if ((size_t)(4 + inner_dns_len) > ct_len) odoh_throw_fault(-201);
    uint16_t pad_len = rd_u16_be(pt + 2 + inner_dns_len);
    if ((size_t)(4 + inner_dns_len + pad_len) != ct_len) odoh_throw_fault(-201);
    for (uint16_t p = 0; p < pad_len; p++) {
        if (pt[4 + inner_dns_len + p] != 0) odoh_throw_fault(-204);
    }

    /* --- Target synthesizes DNS wire response & seals ObliviousDoHResponse --- */
    uint8_t dns_resp[192];
    memcpy(dns_resp, pt + 2, inner_dns_len);
    wr_u16_be(dns_resp + 2, 0x8180u); /* QR=1, NOERROR */
    wr_u16_be(dns_resp + 6, 1u);      /* ANCOUNT=1 */
    size_t rpos = inner_dns_len;
    dns_resp[rpos++] = 0xC0u;
    dns_resp[rpos++] = 0x0Cu;
    wr_u16_be(dns_resp + rpos, 1u);   /* TYPE A */
    wr_u16_be(dns_resp + rpos + 2, 1u);
    wr_u16_be(dns_resp + rpos + 4, 0u);
    wr_u16_be(dns_resp + rpos + 6, 120u);
    wr_u16_be(dns_resp + rpos + 8, 4u);
    dns_resp[rpos + 10] = 198u;
    dns_resp[rpos + 11] = 51u;
    dns_resp[rpos + 12] = 100u;
    dns_resp[rpos + 13] = (uint8_t)(idx & 0xFF);
    rpos += 14;

    /* Derive response key from shared secret + response nonce */
    uint8_t resp_nonce[32];
    crypto_blake2b(resp_nonce, 32, enc_pk, 32);

    uint8_t r_key[32], r_iv[12];
    derive_hpke_key_nonce(srv_shared, resp_nonce, matched->pk_target, "resp", r_key, r_iv);

    uint8_t resp_wire[384];
    size_t resp_pt_len = 2 + rpos + 2;
    size_t resp_enc_len = 32 + resp_pt_len + 16;
    resp_wire[0] = ODOH_MSG_RESPONSE;
    wr_u16_be(resp_wire + 1, 32);
    memcpy(resp_wire + 3, resp_nonce, 32);
    wr_u16_be(resp_wire + 35, (uint16_t)resp_enc_len);

    uint8_t resp_pt[256];
    wr_u16_be(resp_pt, (uint16_t)rpos);
    memcpy(resp_pt + 2, dns_resp, rpos);
    wr_u16_be(resp_pt + 2 + rpos, 0);

    uint8_t *r_enc_body = resp_wire + 37;
    memcpy(r_enc_body, resp_nonce, 32);
    memset(n24, 0, sizeof(n24));
    memcpy(n24, r_iv, 12);
    crypto_aead_lock(
        r_enc_body + 32,
        r_enc_body + 32 + resp_pt_len,
        r_key,
        n24,
        resp_wire,
        35,
        resp_pt,
        resp_pt_len
    );

    /* --- Client unseals ObliviousDoHResponse --- */
    uint8_t cli_key[32], cli_iv[12], cli_pt[256];
    derive_hpke_key_nonce(client_shared, resp_nonce, cfg->pk_target, "resp", cli_key, cli_iv);
    memset(n24, 0, sizeof(n24));
    memcpy(n24, cli_iv, 12);
    if (crypto_aead_unlock(
            cli_pt,
            r_enc_body + 32 + resp_pt_len,
            cli_key,
            n24,
            resp_wire,
            35,
            r_enc_body + 32,
            resp_pt_len
        ) != 0) {
        odoh_throw_fault(-204);
    }

    *out_status = 1;
    return XXH64(cli_pt, resp_pt_len, (uint64_t)(uint32_t)idx);
}
