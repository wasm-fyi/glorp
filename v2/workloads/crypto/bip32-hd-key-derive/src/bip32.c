#include "bip32.h"
#include "hash.h"
#include "monocypher-ed25519.h"
#include <string.h>

static void store_be32_b(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static uint32_t load_be32_b(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}

secp_status_t bip32_master_from_seed(bip32_xkey_t *out, const uint8_t *seed, size_t seed_len) {
    static const uint8_t bkey[12] = "Bitcoin seed";
    uint8_t I[64];
    crypto_sha512_hmac(I, bkey, 12, seed, seed_len);

    u256_t k;
    u256_from_be(&k, I);
    if (!secp_scalar_is_valid(&k)) {
        return (secp_status_t){ 0u, 0xB1u };
    }

    memset(out, 0, sizeof(*out));
    memcpy(out->key, I, 32);
    memcpy(out->chaincode, I + 32, 32);
    out->depth = 0;
    out->child_num = 0;
    out->is_private = 1;

    secp_point_t pt;
    secp_point_mul_base(&pt, &k);
    secp_status_t ps = secp_point_to_compressed(out->pub, &pt);
    if (!ps.ok) return ps;

    uint8_t h160[20];
    hash160(out->pub, 33, h160);
    return (secp_status_t){ 1u, load_be32_b(h160) };
}

secp_status_t bip32_ckd_priv(const bip32_xkey_t *parent, uint32_t index, bip32_xkey_t *child) {
    if (!parent->is_private) {
        return (secp_status_t){ 0u, 0xB2u };
    }

    uint8_t data[37];
    if (index & BIP32_HARDENED) {
        data[0] = 0x00;
        memcpy(data + 1, parent->key, 32);
    } else {
        memcpy(data, parent->pub, 33);
    }
    store_be32_b(data + 33, index);

    uint8_t I[64];
    crypto_sha512_hmac(I, parent->chaincode, 32, data, 37);

    u256_t il, kpar, ki;
    u256_from_be(&il, I);
    u256_from_be(&kpar, parent->key);
    secp_status_t st = secp_scalar_add_mod_n(&ki, &il, &kpar);
    if (!st.ok) return st;

    memset(child, 0, sizeof(*child));
    u256_to_be(child->key, &ki);
    memcpy(child->chaincode, I + 32, 32);
    child->depth = (uint8_t)(parent->depth + 1);
    child->child_num = index;
    child->is_private = 1;

    uint8_t fp160[20];
    hash160(parent->pub, 33, fp160);
    memcpy(child->parent_fp, fp160, 4);

    secp_point_t pt;
    secp_point_mul_base(&pt, &ki);
    secp_status_t ps = secp_point_to_compressed(child->pub, &pt);
    if (!ps.ok) return ps;

    uint8_t cfp[20];
    hash160(child->pub, 33, cfp);
    return (secp_status_t){ 1u, load_be32_b(cfp) };
}

secp_status_t bip32_ckd_pub(const bip32_xkey_t *parent, uint32_t index, bip32_xkey_t *child) {
    if (index & BIP32_HARDENED) {
        return (secp_status_t){ 0u, 0xB3u };
    }

    uint8_t data[37];
    memcpy(data, parent->pub, 33);
    store_be32_b(data + 33, index);

    uint8_t I[64];
    crypto_sha512_hmac(I, parent->chaincode, 32, data, 37);

    u256_t il;
    u256_from_be(&il, I);
    if (!secp_scalar_is_valid(&il)) {
        return (secp_status_t){ 0u, 0xB4u };
    }

    secp_point_t pt_il, pt_par, pt_child;
    secp_status_t ds = secp_point_from_compressed(&pt_par, parent->pub);
    if (!ds.ok) return ds;

    secp_point_mul_base(&pt_il, &il);
    secp_point_add(&pt_child, &pt_il, &pt_par);

    memset(child, 0, sizeof(*child));
    memcpy(child->chaincode, I + 32, 32);
    child->depth = (uint8_t)(parent->depth + 1);
    child->child_num = index;
    child->is_private = 0;

    uint8_t fp160[20];
    hash160(parent->pub, 33, fp160);
    memcpy(child->parent_fp, fp160, 4);

    secp_status_t ps = secp_point_to_compressed(child->pub, &pt_child);
    if (!ps.ok) return ps;

    uint8_t cfp[20];
    hash160(child->pub, 33, cfp);
    return (secp_status_t){ 1u, load_be32_b(cfp) };
}

secp_status_t bip32_derive_path(const bip32_xkey_t *master, const uint32_t *path, size_t path_len, bip32_xkey_t *out) {
    bip32_xkey_t cur = *master;
    secp_status_t st = { 1u, 0u };
    for (size_t i = 0; i < path_len; i++) {
        bip32_xkey_t next;
        st = bip32_ckd_priv(&cur, path[i], &next);
        if (!st.ok) return st;
        cur = next;
    }
    *out = cur;
    return st;
}

void bip32_to_pub(const bip32_xkey_t *priv, bip32_xkey_t *pub) {
    *pub = *priv;
    memset(pub->key, 0, 32);
    pub->is_private = 0;
}

size_t bip32_serialize_base58(const bip32_xkey_t *k, int as_priv, char *out, size_t out_cap) {
    uint8_t raw[78];
    uint32_t ver = as_priv ? 0x0488ADE4u : 0x0488B21Eu;
    store_be32_b(raw, ver);
    raw[4] = k->depth;
    memcpy(raw + 5, k->parent_fp, 4);
    store_be32_b(raw + 9, k->child_num);
    memcpy(raw + 13, k->chaincode, 32);
    if (as_priv) {
        raw[45] = 0x00;
        memcpy(raw + 46, k->key, 32);
    } else {
        memcpy(raw + 45, k->pub, 33);
    }
    return base58check_encode(raw, 78, out, out_cap);
}
