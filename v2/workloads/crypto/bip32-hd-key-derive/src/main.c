#include "glorp_shim.h"
#include "hash.h"
#include "secp256k1.h"
#include "bip32.h"
#include <string.h>

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    // 1. Derive BIP-39 512-bit master seed from mnemonic via PBKDF2-HMAC-SHA512
    const char *mnemonic = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about";
    const char *salt = "mnemonicTREZOR";
    uint8_t bip39_seed[64];
    pbkdf2_hmac_sha512(
        (const uint8_t *)mnemonic, 83,
        (const uint8_t *)salt, 14,
        128,
        bip39_seed, 64
    );
    h = glorp_fnv1a64_bytes(h, bip39_seed, 64);

    // 2. Derive BIP-44 path m/44'/0'/0'/0/0 and m/44'/0'/0'/0/1..3
    bip32_xkey_t master;
    secp_status_t ms = bip32_master_from_seed(&master, bip39_seed, 64);
    h = glorp_fnv1a64_u64(h, ((uint64_t)ms.ok << 32) | ms.tag);

    const uint32_t path_acct[3] = {
        44u | BIP32_HARDENED,
        0u  | BIP32_HARDENED,
        0u  | BIP32_HARDENED
    };
    bip32_xkey_t acct;
    secp_status_t as = bip32_derive_path(&master, path_acct, 3, &acct);
    h = glorp_fnv1a64_u64(h, ((uint64_t)as.ok << 32) | as.tag);

    // Normal derivation branch: /0 (external chain)
    bip32_xkey_t ext_priv, ext_pub;
    secp_status_t es = bip32_ckd_priv(&acct, 0u, &ext_priv);
    h = glorp_fnv1a64_u64(h, ((uint64_t)es.ok << 32) | es.tag);
    bip32_to_pub(&ext_priv, &ext_pub);

    // Verify CKDpriv and CKDpub agree for indices 0..4 (including m/44'/0'/0'/0/0)
    char xprv_buf[128];
    char xpub_buf[128];
    uint8_t dec_buf[128];
    for (uint32_t idx = 0; idx < 5; idx++) {
        bip32_xkey_t child_priv, child_pub_from_pub;
        secp_status_t s1 = bip32_ckd_priv(&ext_priv, idx, &child_priv);
        secp_status_t s2 = bip32_ckd_pub(&ext_pub, idx, &child_pub_from_pub);

        uint32_t pub_match = (s1.ok && s2.ok && s1.tag == s2.tag &&
                              memcmp(child_priv.pub, child_pub_from_pub.pub, 33) == 0 &&
                              memcmp(child_priv.chaincode, child_pub_from_pub.chaincode, 32) == 0) ? 1u : 0u;
        h = glorp_fnv1a64_u64(h, pub_match);
        h = glorp_fnv1a64_bytes(h, child_priv.pub, 33);

        // Verify point decompression lies on secp256k1 curve y^2 == x^3 + 7 (mod p)
        secp_point_t pt;
        secp_status_t ds = secp_point_from_compressed(&pt, child_priv.pub);
        int on_curve = ds.ok ? secp_verify_on_curve(&pt.x, &pt.y) : 0;
        h = glorp_fnv1a64_u64(h, (uint64_t)on_curve);

        // Base58Check serialize & decode roundtrip
        size_t l1 = bip32_serialize_base58(&child_priv, 1, xprv_buf, sizeof(xprv_buf));
        size_t l2 = bip32_serialize_base58(&child_priv, 0, xpub_buf, sizeof(xpub_buf));
        size_t dlen = 0;
        int dec_ok = base58check_decode(xpub_buf, l2, dec_buf, &dlen);
        h = glorp_fnv1a64_u64(h, (uint64_t)(dec_ok && dlen == 78));
        h = glorp_fnv1a64_bytes(h, xprv_buf, l1);
        h = glorp_fnv1a64_bytes(h, xpub_buf, l2);
    }

    // Also verify hardened derivation via CKDpub must fail (returns ok == 0)
    bip32_xkey_t bad_pub;
    secp_status_t bad_st = bip32_ckd_pub(&ext_pub, BIP32_HARDENED, &bad_pub);
    h = glorp_fnv1a64_u64(h, ((uint64_t)bad_st.ok << 32) | bad_st.tag);

    return h;
}
