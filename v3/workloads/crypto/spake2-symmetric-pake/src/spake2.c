#include "spake2.h"
#include "ed25519_ops.h"
#include "sha256.h"
#include "monocypher.h"
#include <string.h>

/* RFC 9382 Section 4 / Appendix B Ed25519 blinding points M and N */
static const uint8_t SPAKE2_M_BYTES[32] = {
    0xd0, 0x48, 0x03, 0x2c, 0x6e, 0xa0, 0xb6, 0xd6,
    0x97, 0xdd, 0xc2, 0xe8, 0x6b, 0xda, 0x85, 0xa3,
    0x3a, 0xda, 0xc9, 0x20, 0xf1, 0xbf, 0x18, 0xe1,
    0xb0, 0xc6, 0xd1, 0x66, 0xa5, 0xce, 0xcd, 0xaf
};

static const uint8_t SPAKE2_N_BYTES[32] = {
    0xd3, 0xbf, 0xb5, 0x18, 0xf4, 0x4f, 0x34, 0x30,
    0xf2, 0x9d, 0x0c, 0x92, 0xaf, 0x50, 0x38, 0x65,
    0xa1, 0xed, 0x32, 0x81, 0xdc, 0x69, 0xb3, 0x5d,
    0xd8, 0x68, 0xba, 0x85, 0xf8, 0x86, 0xc4, 0xab
};

/* Base point B of Ed25519 (y = 4/5 mod p, even x) */
static const uint8_t ED25519_B_BYTES[32] = {
    0x58, 0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x66,
    0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x66,
    0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x66,
    0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x66, 0x66
};

static void derive_password_scalar(uint8_t w[32], const uint8_t *pw, size_t pw_len,
                                   const uint8_t *id_a, size_t id_a_len,
                                   const uint8_t *id_b, size_t id_b_len) {
    uint8_t ikm[64];
    sha256_ctx ctx;
    sha256_init(&ctx);
    sha256_update(&ctx, (const uint8_t *)"SPAKE2-Ed25519-w0", 17);
    sha256_update(&ctx, pw, pw_len);
    sha256_update(&ctx, id_a, id_a_len);
    sha256_update(&ctx, id_b, id_b_len);
    sha256_final(&ctx, ikm);

    sha256_init(&ctx);
    sha256_update(&ctx, (const uint8_t *)"SPAKE2-Ed25519-w1", 17);
    sha256_update(&ctx, ikm, 32);
    sha256_final(&ctx, ikm + 32);

    crypto_eddsa_reduce(w, ikm);
    crypto_wipe(ikm, sizeof(ikm));
}

static void derive_ephemeral_scalar(uint8_t s[32], const uint8_t seed[32], const char *label) {
    uint8_t expanded[64];
    hkdf_sha256(expanded, 64,
                (const uint8_t *)"SPAKE2-ephemeral", 16,
                seed, 32,
                (const uint8_t *)label, strlen(label));
    crypto_eddsa_reduce(s, expanded);
    crypto_wipe(expanded, sizeof(expanded));
}

static void tt_append(sha256_ctx *ctx, const uint8_t *data, size_t len) {
    uint8_t len_le[8];
    uint64_t v = (uint64_t)len;
    for (int i = 0; i < 8; i++) {
        len_le[i] = (uint8_t)(v >> (i * 8));
    }
    sha256_update(ctx, len_le, 8);
    if (len > 0) sha256_update(ctx, data, len);
}

static void derive_session_keys(
    const uint8_t *id_a, size_t id_a_len,
    const uint8_t *id_b, size_t id_b_len,
    const uint8_t pa[32], const uint8_t pb[32],
    const uint8_t z[32], const uint8_t w[32],
    spake2_result *res
) {
    sha256_ctx tt;
    sha256_init(&tt);
    tt_append(&tt, id_a, id_a_len);
    tt_append(&tt, id_b, id_b_len);
    tt_append(&tt, pa, 32);
    tt_append(&tt, pb, 32);
    tt_append(&tt, z, 32);
    tt_append(&tt, w, 32);

    uint8_t k_main[32];
    sha256_final(&tt, k_main);
    memcpy(res->ke, k_main, 16);
    memcpy(res->ka, k_main + 16, 16);

    uint8_t kc[64];
    hkdf_sha256(kc, 64, NULL, 0, res->ka, 16, (const uint8_t *)"ConfirmationKeys", 16);
    memcpy(res->kca, kc, 32);
    memcpy(res->kcb, kc + 32, 32);

    hmac_sha256(res->mac_a, res->kca, 32, pb, 32);
    hmac_sha256(res->mac_b, res->kcb, 32, pa, 32);

    crypto_wipe(k_main, sizeof(k_main));
    crypto_wipe(kc, sizeof(kc));
}

static int validate_peer_share(ge25519_p3 *pt_out, const uint8_t bytes[32]) {
    if (ge25519_frombytes(pt_out, bytes) != 0) return -1;
    if (!ge25519_is_on_curve(pt_out)) return -2;
    if (ge25519_is_identity(pt_out)) return -3;
    ge25519_p3 cof;
    ge25519_mul_cofactor8(&cof, pt_out);
    if (ge25519_is_identity(&cof)) return -4;
    return 0;
}

int spake2_self_test_blinding_points(void) {
    ge25519_p3 M, N, B, test_pt;
    if (validate_peer_share(&M, SPAKE2_M_BYTES) != 0) return -1;
    if (validate_peer_share(&N, SPAKE2_N_BYTES) != 0) return -2;
    if (validate_peer_share(&B, ED25519_B_BYTES) != 0) return -3;

    /* Cross-check our extended-coordinate scalarmult against Monocypher crypto_eddsa_scalarbase */
    uint8_t scalar[32];
    memset(scalar, 0, 32);
    scalar[0] = 73; scalar[1] = 19; scalar[31] = 0x10;
    uint8_t mono_pt[32], our_pt[32];
    crypto_eddsa_scalarbase(mono_pt, scalar);
    ge25519_scalarmult(&test_pt, scalar, &B);
    ge25519_tobytes(our_pt, &test_pt);
    if (crypto_verify32(mono_pt, our_pt) != 0) return -4;
    return 0;
}

int spake2_run_exchange(
    const uint8_t *id_a, size_t id_a_len,
    const uint8_t *id_b, size_t id_b_len,
    const uint8_t *pw_a, size_t pw_a_len,
    const uint8_t *pw_b, size_t pw_b_len,
    const uint8_t seed_x[32],
    const uint8_t seed_y[32],
    const uint8_t *override_pa,
    const uint8_t *override_pb,
    spake2_result *out_a,
    spake2_result *out_b
) {
    memset(out_a, 0, sizeof(*out_a));
    memset(out_b, 0, sizeof(*out_b));

    ge25519_p3 M, N, B;
    if (ge25519_frombytes(&M, SPAKE2_M_BYTES) != 0) return -10;
    if (ge25519_frombytes(&N, SPAKE2_N_BYTES) != 0) return -10;
    if (ge25519_frombytes(&B, ED25519_B_BYTES) != 0) return -10;

    uint8_t w_a[32], w_b[32], x[32], y[32];
    derive_password_scalar(w_a, pw_a, pw_a_len, id_a, id_a_len, id_b, id_b_len);
    derive_password_scalar(w_b, pw_b, pw_b_len, id_a, id_a_len, id_b, id_b_len);
    derive_ephemeral_scalar(x, seed_x, "alice-x");
    derive_ephemeral_scalar(y, seed_y, "bob-y");

    /* Alice: pA = x*B + w_a*M */
    ge25519_p3 X, wM, pA_pt;
    ge25519_scalarmult(&X, x, &B);
    ge25519_scalarmult(&wM, w_a, &M);
    ge25519_add(&pA_pt, &X, &wM);
    uint8_t pA[32];
    ge25519_tobytes(pA, &pA_pt);
    if (override_pa) memcpy(pA, override_pa, 32);

    /* Bob: pB = y*B + w_b*N */
    ge25519_p3 Y, wN, pB_pt;
    ge25519_scalarmult(&Y, y, &B);
    ge25519_scalarmult(&wN, w_b, &N);
    ge25519_add(&pB_pt, &Y, &wN);
    uint8_t pB[32];
    ge25519_tobytes(pB, &pB_pt);
    if (override_pb) memcpy(pB, override_pb, 32);

    /* Alice validates pB (canonical, on-curve, non-identity, non-small-subgroup) */
    ge25519_p3 recv_pB;
    if (validate_peer_share(&recv_pB, pB) != 0) {
        crypto_wipe(w_a, 32); crypto_wipe(w_b, 32);
        crypto_wipe(x, 32); crypto_wipe(y, 32);
        return -1;
    }

    /* Bob validates pA */
    ge25519_p3 recv_pA;
    if (validate_peer_share(&recv_pA, pA) != 0) {
        crypto_wipe(w_a, 32); crypto_wipe(w_b, 32);
        crypto_wipe(x, 32); crypto_wipe(y, 32);
        return -2;
    }

    /* Alice computes Z_A = [8 * x](pB - w_a*N) */
    ge25519_p3 a_wN, neg_a_wN, a_diff, a_xz, zA_pt;
    ge25519_scalarmult(&a_wN, w_a, &N);
    ge25519_neg(&neg_a_wN, &a_wN);
    ge25519_add(&a_diff, &recv_pB, &neg_a_wN);
    ge25519_scalarmult(&a_xz, x, &a_diff);
    ge25519_mul_cofactor8(&zA_pt, &a_xz);
    if (ge25519_is_identity(&zA_pt)) return -3;
    uint8_t zA[32];
    ge25519_tobytes(zA, &zA_pt);

    /* Bob computes Z_B = [8 * y](pA - w_b*M) */
    ge25519_p3 b_wM, neg_b_wM, b_diff, b_yz, zB_pt;
    ge25519_scalarmult(&b_wM, w_b, &M);
    ge25519_neg(&neg_b_wM, &b_wM);
    ge25519_add(&b_diff, &recv_pA, &neg_b_wM);
    ge25519_scalarmult(&b_yz, y, &b_diff);
    ge25519_mul_cofactor8(&zB_pt, &b_yz);
    if (ge25519_is_identity(&zB_pt)) return -4;
    uint8_t zB[32];
    ge25519_tobytes(zB, &zB_pt);

    derive_session_keys(id_a, id_a_len, id_b, id_b_len, pA, pB, zA, w_a, out_a);
    derive_session_keys(id_a, id_a_len, id_b, id_b_len, pA, pB, zB, w_b, out_b);

    int ke_match = (crypto_verify32(out_a->ke, out_b->ke) == 0);
    int mac_a_ok = (crypto_verify32(out_a->mac_a, out_b->mac_a) == 0);
    int mac_b_ok = (crypto_verify32(out_a->mac_b, out_b->mac_b) == 0);
    int ok = ke_match && mac_a_ok && mac_b_ok;

    out_a->valid = ok;
    out_b->valid = ok;

    crypto_wipe(w_a, 32); crypto_wipe(w_b, 32);
    crypto_wipe(x, 32); crypto_wipe(y, 32);
    return ok ? 0 : -5;
}
