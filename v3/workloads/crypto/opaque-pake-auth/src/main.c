#include "opaque.h"
#include "glorp_shim.h"
#include <string.h>

static void fill_det(uint8_t *buf, size_t len, uint64_t *rng) {
    for (size_t i = 0; i < len; i += 8) {
        uint64_t w = glorp_splitmix64(rng);
        size_t take = (len - i < 8) ? (len - i) : 8;
        memcpy(buf + i, &w, take);
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0x9383094960012345ULL;
    uint8_t srv_seed[64];
    fill_det(srv_seed, sizeof(srv_seed), &rng);

    OpaqueServerSetup srv;
    opaque_server_setup(&srv, srv_seed);

    uint64_t acc = glorp_fnv1a64_init();

    const char *passwords[3] = {
        "correct-horse-battery-staple-9383",
        "opaque-ristretto255-pake-passphrase!",
        "zero-knowledge-client-auth-key-2026"
    };

    for (int u = 0; u < 3; u++) {
        uint8_t cred_id[32], reg_blind[64], env_nonce[12];
        fill_det(cred_id, 32, &rng);
        fill_det(reg_blind, 64, &rng);
        fill_det(env_nonce, 12, &rng);

        OpaqueRegistrationRecord rec;
        uint8_t reg_export_key[64];
        size_t pwd_len = strlen(passwords[u]);

        if (!opaque_register(&srv, (const uint8_t *)passwords[u], pwd_len, cred_id, reg_blind, env_nonce, &rec, reg_export_key)) {
            return 0;
        }

        uint8_t login_blind[64], c_ephem[32], c_nonce[32], s_ephem[32], s_nonce[32], mask_nonce[32];
        fill_det(login_blind, 64, &rng);
        fill_det(c_ephem, 32, &rng);
        fill_det(c_nonce, 32, &rng);
        fill_det(s_ephem, 32, &rng);
        fill_det(s_nonce, 32, &rng);
        fill_det(mask_nonce, 32, &rng);

        OpaqueClientLoginState c_st;
        OpaqueKE1 ke1;
        if (!opaque_client_start_login((const uint8_t *)passwords[u], pwd_len, login_blind, c_ephem, c_nonce, &c_st, &ke1)) {
            return 0;
        }

        OpaqueServerLoginState s_st;
        OpaqueKE2 ke2;
        if (!opaque_server_respond_login(&srv, &rec, &ke1, s_ephem, s_nonce, mask_nonce, &s_st, &ke2)) {
            return 0;
        }

        OpaqueKE3 ke3;
        uint8_t c_session[64], login_export_key[64];
        if (!opaque_client_finish_login(&c_st, &ke1, &ke2, (const uint8_t *)passwords[u], pwd_len, &ke3, c_session, login_export_key)) {
            return 0;
        }

        if (!opaque_server_finish_login(&s_st, &ke3)) {
            return 0;
        }

        /* Verify client & server derived identical session keys & export key matches registration */
        if (memcmp(c_session, s_st.session_key, 64) != 0) return 0;
        if (memcmp(reg_export_key, login_export_key, 64) != 0) return 0;

        /* Negative test: wrong password MUST fail AES-GCM envelope decryption */
        uint8_t wrong_pwd[32];
        memcpy(wrong_pwd, passwords[u], pwd_len);
        wrong_pwd[0] ^= 0x55;
        OpaqueClientLoginState bad_st;
        OpaqueKE1 bad_ke1;
        OpaqueServerLoginState bad_s_st;
        OpaqueKE2 bad_ke2;
        OpaqueKE3 bad_ke3;
        uint8_t bad_sess[64], bad_exp[64];
        opaque_client_start_login(wrong_pwd, pwd_len, login_blind, c_ephem, c_nonce, &bad_st, &bad_ke1);
        opaque_server_respond_login(&srv, &rec, &bad_ke1, s_ephem, s_nonce, mask_nonce, &bad_s_st, &bad_ke2);
        if (opaque_client_finish_login(&bad_st, &bad_ke1, &bad_ke2, wrong_pwd, pwd_len, &bad_ke3, bad_sess, bad_exp)) {
            return 0;
        }

        /* Negative test: tampered client MAC MUST fail server finish */
        OpaqueKE3 tampered_ke3 = ke3;
        tampered_ke3.client_mac[0] ^= 0x01;
        if (opaque_server_finish_login(&s_st, &tampered_ke3)) {
            return 0;
        }

        acc = glorp_fnv1a64_bytes(acc, c_session, 64);
        acc = glorp_fnv1a64_bytes(acc, login_export_key, 64);
    }

    return acc;
}
