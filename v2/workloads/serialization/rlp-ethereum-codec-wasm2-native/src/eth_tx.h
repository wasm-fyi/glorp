#ifndef ETH_TX_H
#define ETH_TX_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    uint8_t address[20];
    uint8_t storage_keys[4][32];
    size_t key_count;
} eth_access_entry_t;

typedef struct {
    uint8_t tx_type; /* 0 = Legacy, 1 = EIP-2930, 2 = EIP-1559 */
    uint64_t chain_id;
    uint64_t nonce;
    uint64_t max_priority_fee;
    uint64_t max_fee_or_gas_price;
    uint64_t gas_limit;
    bool has_to;
    uint8_t to[20];
    uint8_t value_be[32];
    const uint8_t *data;
    size_t data_len;
    const eth_access_entry_t *access_list;
    size_t access_count;
    uint64_t v_or_y_parity;
    uint8_t r_be[32];
    uint8_t s_be[32];
} eth_tx_t;

size_t eth_encode_tx(const eth_tx_t *tx, uint8_t *out, size_t cap);
size_t eth_encode_mpt_node(uint8_t *out, size_t cap, uint64_t seed);

#endif
