#ifndef BIP32_H
#define BIP32_H

#include <stdint.h>
#include <stddef.h>
#include "secp256k1.h"

#define BIP32_HARDENED 0x80000000u

typedef struct {
    uint8_t key[32];
    uint8_t pub[33];
    uint8_t chaincode[32];
    uint8_t depth;
    uint8_t parent_fp[4];
    uint32_t child_num;
    int is_private;
} bip32_xkey_t;

secp_status_t bip32_master_from_seed(bip32_xkey_t *out, const uint8_t *seed, size_t seed_len);
secp_status_t bip32_ckd_priv(const bip32_xkey_t *parent, uint32_t index, bip32_xkey_t *child);
secp_status_t bip32_ckd_pub(const bip32_xkey_t *parent, uint32_t index, bip32_xkey_t *child);
secp_status_t bip32_derive_path(const bip32_xkey_t *master, const uint32_t *path, size_t path_len, bip32_xkey_t *out);

void bip32_to_pub(const bip32_xkey_t *priv, bip32_xkey_t *pub);
size_t bip32_serialize_base58(const bip32_xkey_t *k, int as_priv, char *out, size_t out_cap);

#endif
