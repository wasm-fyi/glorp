#include "hmac_drbg.h"
#include <string.h>

static void drbg_update(const HmacSlice *provided, size_t num_provided) {
    uint8_t k[32], v[32];
    mm_drbg_read_k(k);
    mm_drbg_read_v(v);

    const uint8_t sep0 = 0x00u;
    const uint8_t sep1 = 0x01u;

    HmacSlice s1[8];
    size_t n1 = 0;
    s1[n1++] = (HmacSlice){v, 32};
    s1[n1++] = (HmacSlice){&sep0, 1};
    for (size_t i = 0; i < num_provided && n1 < 8; i++) {
        if (provided[i].len > 0) s1[n1++] = provided[i];
    }

    hmac_sha256_slices(k, s1, n1, k);
    HmacSlice sv = {v, 32};
    hmac_sha256_slices(k, &sv, 1, v);

    int has_data = 0;
    for (size_t i = 0; i < num_provided; i++) {
        if (provided[i].len > 0) {
            has_data = 1;
            break;
        }
    }

    if (has_data) {
        HmacSlice s2[8];
        size_t n2 = 0;
        s2[n2++] = (HmacSlice){v, 32};
        s2[n2++] = (HmacSlice){&sep1, 1};
        for (size_t i = 0; i < num_provided && n2 < 8; i++) {
            if (provided[i].len > 0) s2[n2++] = provided[i];
        }
        hmac_sha256_slices(k, s2, n2, k);
        HmacSlice sv2 = {v, 32};
        hmac_sha256_slices(k, &sv2, 1, v);
    }

    /* Commit updated (K, V) back into private multi-memory bank and scrub stack copies */
    mm_drbg_write_k(k);
    mm_drbg_write_v(v);
    memset(k, 0, sizeof(k));
    memset(v, 0, sizeof(v));
}

void hmac_drbg_instantiate(const uint8_t *entropy, size_t entropy_len,
                           const uint8_t *nonce, size_t nonce_len,
                           const uint8_t *pers, size_t pers_len) {
    uint8_t k[32], v[32];
    memset(k, 0x00, 32);
    memset(v, 0x01, 32);
    mm_drbg_write_k(k);
    mm_drbg_write_v(v);
    memset(k, 0, 32);
    memset(v, 0, 32);

    HmacSlice seed_material[3] = {
        {entropy, entropy_len},
        {nonce, nonce_len},
        {pers, pers_len}
    };
    drbg_update(seed_material, 3);
    mm_drbg_set_counter(1ULL);
}

void hmac_drbg_reseed(const uint8_t *entropy, size_t entropy_len,
                      const uint8_t *add_input, size_t add_len) {
    HmacSlice seed_material[2] = {
        {entropy, entropy_len},
        {add_input, add_len}
    };
    drbg_update(seed_material, 2);
    mm_drbg_set_counter(1ULL);
}

int hmac_drbg_generate(uint8_t *out, size_t out_len,
                       const uint8_t *add_input, size_t add_len) {
    uint64_t rc = mm_drbg_get_counter();
    if (rc == 0ULL || rc > (1ULL << 48)) {
        return -1;
    }

    if (add_input != NULL && add_len > 0) {
        HmacSlice add_slice = {add_input, add_len};
        drbg_update(&add_slice, 1);
    }

    uint8_t k[32], v[32];
    mm_drbg_read_k(k);
    mm_drbg_read_v(v);

    size_t pos = 0;
    while (pos < out_len) {
        HmacSlice sv = {v, 32};
        hmac_sha256_slices(k, &sv, 1, v);
        size_t take = out_len - pos;
        if (take > 32) take = 32;
        memcpy(out + pos, v, take);
        pos += take;
    }

    mm_drbg_write_v(v);
    memset(k, 0, sizeof(k));
    memset(v, 0, sizeof(v));

    HmacSlice add_slice = {add_input, (add_input != NULL) ? add_len : 0};
    drbg_update(&add_slice, (add_input != NULL && add_len > 0) ? 1 : 0);
    mm_drbg_set_counter(rc + 1ULL);
    return 0;
}
