#include "eth_tx.h"
#include "rlp.h"

static void encode_access_list(rlp_enc_t *enc, const eth_access_entry_t *entries, size_t count) {
    rlp_enc_begin_list(enc);
    for (size_t i = 0; i < count; i++) {
        rlp_enc_begin_list(enc);
        rlp_enc_bytes(enc, entries[i].address, 20);
        rlp_enc_begin_list(enc);
        for (size_t k = 0; k < entries[i].key_count; k++) {
            rlp_enc_bytes(enc, entries[i].storage_keys[k], 32);
        }
        rlp_enc_end_list(enc);
        rlp_enc_end_list(enc);
    }
    rlp_enc_end_list(enc);
}

size_t eth_encode_tx(const eth_tx_t *tx, uint8_t *out, size_t cap) {
    if (!tx || !out || cap < 4) return 0;

    rlp_enc_t enc;
    size_t offset = 0;
    if (tx->tx_type == 1 || tx->tx_type == 2) {
        out[0] = tx->tx_type;
        offset = 1;
    }

    rlp_enc_init(&enc, out + offset, cap - offset);
    rlp_enc_begin_list(&enc);

    if (tx->tx_type == 0) {
        rlp_enc_u64(&enc, tx->nonce);
        rlp_enc_u64(&enc, tx->max_fee_or_gas_price);
        rlp_enc_u64(&enc, tx->gas_limit);
        rlp_enc_bytes(&enc, tx->to, tx->has_to ? 20 : 0);
        rlp_enc_u256_be(&enc, tx->value_be);
        rlp_enc_bytes(&enc, tx->data, tx->data_len);
        rlp_enc_u64(&enc, tx->v_or_y_parity);
        rlp_enc_u256_be(&enc, tx->r_be);
        rlp_enc_u256_be(&enc, tx->s_be);
    } else if (tx->tx_type == 1) {
        rlp_enc_u64(&enc, tx->chain_id);
        rlp_enc_u64(&enc, tx->nonce);
        rlp_enc_u64(&enc, tx->max_fee_or_gas_price);
        rlp_enc_u64(&enc, tx->gas_limit);
        rlp_enc_bytes(&enc, tx->to, tx->has_to ? 20 : 0);
        rlp_enc_u256_be(&enc, tx->value_be);
        rlp_enc_bytes(&enc, tx->data, tx->data_len);
        encode_access_list(&enc, tx->access_list, tx->access_count);
        rlp_enc_u64(&enc, tx->v_or_y_parity);
        rlp_enc_u256_be(&enc, tx->r_be);
        rlp_enc_u256_be(&enc, tx->s_be);
    } else {
        rlp_enc_u64(&enc, tx->chain_id);
        rlp_enc_u64(&enc, tx->nonce);
        rlp_enc_u64(&enc, tx->max_priority_fee);
        rlp_enc_u64(&enc, tx->max_fee_or_gas_price);
        rlp_enc_u64(&enc, tx->gas_limit);
        rlp_enc_bytes(&enc, tx->to, tx->has_to ? 20 : 0);
        rlp_enc_u256_be(&enc, tx->value_be);
        rlp_enc_bytes(&enc, tx->data, tx->data_len);
        encode_access_list(&enc, tx->access_list, tx->access_count);
        rlp_enc_u64(&enc, tx->v_or_y_parity);
        rlp_enc_u256_be(&enc, tx->r_be);
        rlp_enc_u256_be(&enc, tx->s_be);
    }

    rlp_enc_end_list(&enc);
    if (enc.err || enc.depth != 0) return 0;
    return offset + enc.len;
}

size_t eth_encode_mpt_node(uint8_t *out, size_t cap, uint64_t seed) {
    rlp_enc_t enc;
    rlp_enc_init(&enc, out, cap);

    /* 17-element Merkle-Patricia-Trie branch node with inline leaf & 32-byte hashes */
    rlp_enc_begin_list(&enc);
    for (size_t i = 0; i < 16; i++) {
        uint64_t h = seed ^ ((uint64_t)i * 0x9e3779b97f4a7c15ULL);
        if ((h & 3u) == 0u) {
            rlp_enc_bytes(&enc, NULL, 0);
        } else if ((h & 3u) == 1u) {
            /* Inline compact leaf node [hp_path, account_rlp] */
            rlp_enc_begin_list(&enc);
            uint8_t hp[4] = { 0x20u, (uint8_t)(h & 0xffu), (uint8_t)((h >> 8) & 0xffu), (uint8_t)i };
            rlp_enc_bytes(&enc, hp, 4);
            uint8_t bal[8];
            for (size_t b = 0; b < 8; b++) bal[b] = (uint8_t)((h >> (b * 8)) & 0xffu);
            rlp_enc_bytes(&enc, bal, 8);
            rlp_enc_end_list(&enc);
        } else {
            uint8_t digest[32];
            for (size_t b = 0; b < 32; b++) {
                digest[b] = (uint8_t)((h >> ((b % 8) * 8)) ^ (b * 17u + i));
            }
            rlp_enc_bytes(&enc, digest, 32);
        }
    }
    rlp_enc_bytes(&enc, NULL, 0);
    rlp_enc_end_list(&enc);
    return (enc.err || enc.depth != 0) ? 0 : enc.len;
}
