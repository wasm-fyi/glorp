#include "rlp.h"
#include "eth_tx.h"
#include "glorp_shim.h"
#include <string.h>

static bool check_vec(const uint8_t *actual, size_t actual_len, const uint8_t *exp, size_t exp_len) {
    if (actual_len != exp_len) return false;
    return memcmp(actual, exp, exp_len) == 0;
}

static bool verify_canonical_vectors(void) {
    uint8_t buf[256];
    rlp_enc_t enc;
    rlp_node_t *root = NULL;

    /* 1. "dog" -> [0x83, 'd', 'o', 'g'] */
    rlp_enc_init(&enc, buf, sizeof(buf));
    rlp_enc_bytes(&enc, (const uint8_t *)"dog", 3);
    const uint8_t exp_dog[] = { 0x83, 'd', 'o', 'g' };
    if (enc.err || !check_vec(buf, enc.len, exp_dog, sizeof(exp_dog))) return false;
    if (!rlp_decode_canonical(buf, enc.len, &root) || root->kind != RLP_BYTES || root->len != 3) return false;

    /* 2. ["cat", "dog"] -> [0xc8, 0x83, 'c','a','t', 0x83, 'd','o','g'] */
    rlp_enc_init(&enc, buf, sizeof(buf));
    rlp_enc_begin_list(&enc);
    rlp_enc_bytes(&enc, (const uint8_t *)"cat", 3);
    rlp_enc_bytes(&enc, (const uint8_t *)"dog", 3);
    rlp_enc_end_list(&enc);
    const uint8_t exp_list[] = { 0xc8, 0x83, 'c', 'a', 't', 0x83, 'd', 'o', 'g' };
    if (enc.err || !check_vec(buf, enc.len, exp_list, sizeof(exp_list))) return false;
    if (!rlp_decode_canonical(buf, enc.len, &root) || root->kind != RLP_LIST || root->child_count != 2) return false;

    /* 3. Set theoretical representation of 3: [ [], [[]], [ [], [[]] ] ] */
    rlp_enc_init(&enc, buf, sizeof(buf));
    rlp_enc_begin_list(&enc);
      rlp_enc_begin_list(&enc); rlp_enc_end_list(&enc);
      rlp_enc_begin_list(&enc);
        rlp_enc_begin_list(&enc); rlp_enc_end_list(&enc);
      rlp_enc_end_list(&enc);
      rlp_enc_begin_list(&enc);
        rlp_enc_begin_list(&enc); rlp_enc_end_list(&enc);
        rlp_enc_begin_list(&enc);
          rlp_enc_begin_list(&enc); rlp_enc_end_list(&enc);
        rlp_enc_end_list(&enc);
      rlp_enc_end_list(&enc);
    rlp_enc_end_list(&enc);
    const uint8_t exp_set3[] = { 0xc7, 0xc0, 0xc1, 0xc0, 0xc3, 0xc0, 0xc1, 0xc0 };
    if (enc.err || !check_vec(buf, enc.len, exp_set3, sizeof(exp_set3))) return false;
    if (!rlp_decode_canonical(buf, enc.len, &root)) return false;

    /* 4. Integer 0 -> 0x80, 15 -> 0x0f, 1024 -> 0x82 0x04 0x00 */
    rlp_enc_init(&enc, buf, sizeof(buf));
    rlp_enc_begin_list(&enc);
    rlp_enc_u64(&enc, 0);
    rlp_enc_u64(&enc, 15);
    rlp_enc_u64(&enc, 1024);
    rlp_enc_end_list(&enc);
    const uint8_t exp_ints[] = { 0xc5, 0x80, 0x0f, 0x82, 0x04, 0x00 };
    if (enc.err || !check_vec(buf, enc.len, exp_ints, sizeof(exp_ints))) return false;
    if (!rlp_decode_canonical(buf, enc.len, &root) || root->child_count != 3) return false;
    uint64_t v0 = 99, v1 = 99, v2 = 99;
    if (!rlp_decode_u64(root->children[0], &v0) || v0 != 0) return false;
    if (!rlp_decode_u64(root->children[1], &v1) || v1 != 15) return false;
    if (!rlp_decode_u64(root->children[2], &v2) || v2 != 1024) return false;

    /* 5. Non-canonical encodings MUST be rejected */
    const uint8_t bad1[] = { 0x81, 0x00 }; /* single byte < 0x80 with 0x81 prefix */
    const uint8_t bad2[] = { 0x81, 0x7f };
    const uint8_t bad3[] = { 0xb8, 0x03, 'd', 'o', 'g' }; /* short string in long form */
    const uint8_t bad4[] = { 0xb9, 0x00, 0x38, 'a' }; /* leading zero in length-of-length */
    const uint8_t bad5[] = { 0xf8, 0x02, 0x01, 0x02 }; /* short list in long form */
    const uint8_t bad6[] = { 0x83, 'd', 'o' }; /* truncated */
    if (rlp_decode_canonical(bad1, sizeof(bad1), &root)) return false;
    if (rlp_decode_canonical(bad2, sizeof(bad2), &root)) return false;
    if (rlp_decode_canonical(bad3, sizeof(bad3), &root)) return false;
    if (rlp_decode_canonical(bad4, sizeof(bad4), &root)) return false;
    if (rlp_decode_canonical(bad5, sizeof(bad5), &root)) return false;
    if (rlp_decode_canonical(bad6, sizeof(bad6), &root)) return false;

    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_canonical_vectors()) return 0;

    uint64_t checksum = glorp_fnv1a64_init();
    uint64_t rng = 0x524c505f45544831ULL;

    uint8_t wire_a[4096];
    uint8_t wire_b[4096];
    uint8_t calldata[512];
    eth_access_entry_t access[4];

    for (uint32_t round = 0; round < 128; round++) {
        glorp_heap_reset();

        eth_tx_t tx;
        memset(&tx, 0, sizeof(tx));
        tx.tx_type = (uint8_t)(round % 3);
        tx.chain_id = 1u + (round % 5u);
        tx.nonce = (round % 7 == 0) ? 0ULL : (glorp_splitmix64(&rng) & 0xfffffULL);
        tx.max_priority_fee = 1500000000ULL + (round * 1234567ULL);
        tx.max_fee_or_gas_price = tx.max_priority_fee + 25000000000ULL;
        tx.gas_limit = 21000ULL + (round * 1024ULL);
        tx.has_to = (round % 11 != 0);

        for (size_t i = 0; i < 20; i++) {
            tx.to[i] = (uint8_t)((glorp_splitmix64(&rng) >> 8) & 0xffu);
        }
        uint64_t val_lo = glorp_splitmix64(&rng);
        for (size_t i = 0; i < 8; i++) {
            tx.value_be[24 + i] = (uint8_t)((val_lo >> ((7 - i) * 8)) & 0xffu);
        }
        if ((round & 3u) == 0u) {
            memset(tx.value_be, 0, 32);
        }

        size_t dlen = (round * 37u) % 480u;
        for (size_t i = 0; i < dlen; i++) {
            calldata[i] = (uint8_t)((glorp_splitmix64(&rng) + i) & 0xffu);
        }
        tx.data = calldata;
        tx.data_len = dlen;

        size_t ac_cnt = (tx.tx_type == 0) ? 0 : (1u + (round % 4u));
        for (size_t a = 0; a < ac_cnt; a++) {
            for (size_t b = 0; b < 20; b++) {
                access[a].address[b] = (uint8_t)((glorp_splitmix64(&rng) >> 16) & 0xffu);
            }
            access[a].key_count = 1u + ((round + a) % 3u);
            for (size_t k = 0; k < access[a].key_count; k++) {
                for (size_t b = 0; b < 32; b++) {
                    access[a].storage_keys[k][b] = (uint8_t)((glorp_splitmix64(&rng) >> 24) & 0xffu);
                }
            }
        }
        tx.access_list = access;
        tx.access_count = ac_cnt;

        tx.v_or_y_parity = (tx.tx_type == 0) ? (27u + (round & 1u)) : (round & 1u);
        for (size_t b = 0; b < 32; b++) {
            tx.r_be[b] = (uint8_t)((glorp_splitmix64(&rng) >> 4) & 0xffu);
            tx.s_be[b] = (uint8_t)((glorp_splitmix64(&rng) >> 12) & 0xffu);
        }

        size_t wire_len = eth_encode_tx(&tx, wire_a, sizeof(wire_a));
        if (wire_len == 0) return 0;

        size_t rlp_off = (tx.tx_type == 0) ? 0 : 1;
        rlp_node_t *decoded = NULL;
        if (!rlp_decode_canonical(wire_a + rlp_off, wire_len - rlp_off, &decoded)) return 0;

        uint64_t dec_nonce = 0;
        size_t nonce_idx = (tx.tx_type == 0) ? 0 : 1;
        if (!rlp_decode_u64(decoded->children[nonce_idx], &dec_nonce) || dec_nonce != tx.nonce) return 0;

        rlp_enc_t re;
        rlp_enc_init(&re, wire_b, sizeof(wire_b));
        rlp_enc_node(&re, decoded);
        if (re.err || !check_vec(wire_a + rlp_off, wire_len - rlp_off, wire_b, re.len)) return 0;

        checksum = glorp_fnv1a64_bytes(checksum, wire_a, wire_len);

        /* Also encode, validate, and re-encode an MPT branch node */
        size_t mpt_len = eth_encode_mpt_node(wire_a, sizeof(wire_a), glorp_splitmix64(&rng));
        if (mpt_len == 0) return 0;
        rlp_node_t *mpt_root = NULL;
        if (!rlp_decode_canonical(wire_a, mpt_len, &mpt_root) || mpt_root->child_count != 17) return 0;

        rlp_enc_init(&re, wire_b, sizeof(wire_b));
        rlp_enc_node(&re, mpt_root);
        if (re.err || !check_vec(wire_a, mpt_len, wire_b, re.len)) return 0;

        checksum = glorp_fnv1a64_bytes(checksum, wire_b, re.len);
    }

    return checksum;
}
