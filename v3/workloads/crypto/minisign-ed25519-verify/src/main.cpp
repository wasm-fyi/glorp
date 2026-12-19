#include "minisign.hpp"
#include "glorp_shim.h"
#include "monocypher.h"
#include "monocypher-ed25519.h"
#include <string.h>

static void build_signed_artifact(
    const uint8_t seed_in[32],
    const uint8_t key_id[8],
    const uint8_t *msg,
    size_t msg_len,
    bool prehashed,
    const char *trusted_comment,
    char *pk_buf, size_t &pk_len,
    char *sig_buf, size_t &sig_len
) {
    uint8_t seed[32];
    memcpy(seed, seed_in, 32);
    uint8_t sk[64], pk[32];
    crypto_ed25519_key_pair(sk, pk, seed);

    ms::PublicKey pub{};
    pub.alg[0] = 'E';
    pub.alg[1] = 'd';
    memcpy(pub.key_id, key_id, 8);
    memcpy(pub.pk, pk, 32);
    pk_len = ms::format_pubkey(pub, "minisign public key 7A4F2C10", pk_buf, 256);

    ms::Signature sig{};
    sig.alg[0] = 'E';
    sig.alg[1] = prehashed ? 'D' : 'd';
    sig.prehashed = prehashed;
    memcpy(sig.key_id, key_id, 8);

    if (prehashed) {
        uint8_t digest[64];
        crypto_blake2b(digest, 64, msg, msg_len);
        crypto_ed25519_sign(sig.sig, sk, digest, 64);
    } else {
        crypto_ed25519_sign(sig.sig, sk, msg, msg_len);
    }

    size_t tc_len = strlen(trusted_comment);
    memcpy(sig.trusted_comment, trusted_comment, tc_len);
    sig.trusted_comment[tc_len] = '\0';
    sig.trusted_comment_len = tc_len;

    uint8_t global_msg[320];
    memcpy(global_msg, sig.sig, 64);
    memcpy(global_msg + 64, sig.trusted_comment, tc_len);
    crypto_ed25519_sign(sig.global_sig, sk, global_msg, 64 + tc_len);

    sig_len = ms::format_sigfile(sig, "signature from minisign secret key", sig_buf, 512);
    crypto_wipe(sk, sizeof(sk));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    static const uint8_t seed1[32] = {
        0x41,0x7e,0x19,0xa2,0x0c,0x88,0x3f,0x54,0x91,0x2b,0x6d,0xe4,0x07,0xc3,0x5a,0x18,
        0xd2,0x49,0x80,0xf6,0x3e,0x11,0xa7,0x62,0x9c,0x50,0x0d,0xb8,0x73,0x2e,0x4f,0x95
    };
    static const uint8_t seed2[32] = {
        0x99,0x10,0x22,0x33,0x44,0x55,0x66,0x77,0x88,0xaa,0xbb,0xcc,0xdd,0xee,0xff,0x01,
        0x12,0x23,0x34,0x45,0x56,0x67,0x78,0x89,0x9a,0xab,0xbc,0xcd,0xde,0xef,0xf0,0x21
    };
    static const uint8_t kid1[8] = {0x10,0x2c,0x4f,0x7a,0x91,0xb3,0xd5,0xe7};
    static const uint8_t kid2[8] = {0xaa,0xbb,0xcc,0xdd,0x11,0x22,0x33,0x44};

    uint8_t msg[256];
    uint64_t rng = 0xdeadbeefcafebabeULL;
    for (size_t i = 0; i < sizeof(msg); i += 8) {
        uint64_t w = glorp_splitmix64(&rng);
        memcpy(msg + i, &w, 8);
    }

    char pk1[256], pk2[256], sig_pre[512], sig_leg[512];
    size_t pk1_len = 0, pk2_len = 0, sig_pre_len = 0, sig_leg_len = 0;

    build_signed_artifact(
        seed1, kid1, msg, sizeof(msg), true,
        "timestamp:1766000000\tfile:release-v3.tar.zst\thashed",
        pk1, pk1_len, sig_pre, sig_pre_len
    );
    build_signed_artifact(
        seed2, kid2, msg, 96, false,
        "timestamp:1766000100\tfile:manifest.json",
        pk2, pk2_len, sig_leg, sig_leg_len
    );

    uint64_t acc = glorp_fnv1a64_init();
    ms::VerifyContext ctx{};

    // Case 1: Valid prehashed ("ED") signature -> returns 0
    ctx.pubkey_text = pk1; ctx.pubkey_len = pk1_len;
    ctx.sigfile_text = sig_pre; ctx.sigfile_len = sig_pre_len;
    ctx.message = msg; ctx.message_len = sizeof(msg);
    int32_t r1 = wasm_verify_minisign(&ctx);
    if (r1 != 0) return 0;
    acc = glorp_fnv1a64_bytes(acc, ctx.parsed_sig.sig, 64);

    // Case 2: Valid legacy ("Ed") signature -> returns 0
    memset(&ctx, 0, sizeof(ctx));
    ctx.pubkey_text = pk2; ctx.pubkey_len = pk2_len;
    ctx.sigfile_text = sig_leg; ctx.sigfile_len = sig_leg_len;
    ctx.message = msg; ctx.message_len = 96;
    int32_t r2 = wasm_verify_minisign(&ctx);
    if (r2 != 0) return 0;
    acc = glorp_fnv1a64_bytes(acc, ctx.parsed_sig.global_sig, 64);

    // Case 3: Key-ID mismatch (pk2 vs sig_pre) -> throws $exn_key_id_mismatch (2)
    memset(&ctx, 0, sizeof(ctx));
    ctx.pubkey_text = pk2; ctx.pubkey_len = pk2_len;
    ctx.sigfile_text = sig_pre; ctx.sigfile_len = sig_pre_len;
    ctx.message = msg; ctx.message_len = sizeof(msg);
    int32_t r3 = wasm_verify_minisign(&ctx);
    if (r3 != 2) return 0;

    // Case 4: Primary signature forgery (tamper message byte) -> throws $exn_primary_forgery (3)
    msg[17] ^= 0x01;
    memset(&ctx, 0, sizeof(ctx));
    ctx.pubkey_text = pk1; ctx.pubkey_len = pk1_len;
    ctx.sigfile_text = sig_pre; ctx.sigfile_len = sig_pre_len;
    ctx.message = msg; ctx.message_len = sizeof(msg);
    int32_t r4 = wasm_verify_minisign(&ctx);
    if (r4 != 3) return 0;
    msg[17] ^= 0x01;

    // Case 5: Trusted comment forgery -> throws $exn_global_forgery (4)
    char sig_tampered[512];
    memcpy(sig_tampered, sig_pre, sig_pre_len + 1);
    char *tc_hit = strstr(sig_tampered, "release-v3");
    if (!tc_hit) return 0;
    tc_hit[0] = 'R';
    memset(&ctx, 0, sizeof(ctx));
    ctx.pubkey_text = pk1; ctx.pubkey_len = pk1_len;
    ctx.sigfile_text = sig_tampered; ctx.sigfile_len = sig_pre_len;
    ctx.message = msg; ctx.message_len = sizeof(msg);
    int32_t r5 = wasm_verify_minisign(&ctx);
    if (r5 != 4) return 0;

    // Case 6: Corrupted Base64 -> throws $exn_parse_err (1)
    char bad_sig[512];
    memcpy(bad_sig, sig_pre, sig_pre_len + 1);
    bad_sig[60] = '!';
    memset(&ctx, 0, sizeof(ctx));
    ctx.pubkey_text = pk1; ctx.pubkey_len = pk1_len;
    ctx.sigfile_text = bad_sig; ctx.sigfile_len = sig_pre_len;
    ctx.message = msg; ctx.message_len = sizeof(msg);
    int32_t r6 = wasm_verify_minisign(&ctx);
    if (r6 != 1) return 0;

    acc = glorp_fnv1a64_u64(acc, (uint64_t)((r1 << 0) | (r2 << 3) | (r3 << 6) | (r4 << 9) | (r5 << 12) | (r6 << 15)));
    return acc;
}
