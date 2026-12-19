#include "eax.hpp"
#include "glorp_shim.h"

namespace {

static void omac1_t(const AES_ctx *aes, uint8_t tag_byte, const uint8_t *data, size_t len, int32_t out_slot) {
    uint8_t block[16];
    for (int i = 0; i < 15; ++i) block[i] = 0;
    block[15] = tag_byte;

    // Initial CBC-MAC block: X = AES_K([0..0, tag_byte])
    AES_ECB_encrypt(aes, block);
    eax_load_slot(3, block);

    if (len == 0) {
        eax_omac_pad_xor(3, block, 0);
        eax_store_slot(3, block);
        AES_ECB_encrypt(aes, block);
        eax_load_slot(out_slot, block);
        return;
    }

    size_t pos = 0;
    while (pos + 16 < len) {
        eax_xor_m0_into_slot(3, data + pos);
        eax_store_slot(3, block);
        AES_ECB_encrypt(aes, block);
        eax_load_slot(3, block);
        pos += 16;
    }

    uint32_t rem = static_cast<uint32_t>(len - pos);
    eax_omac_pad_xor(3, data + pos, rem);
    eax_store_slot(3, block);
    AES_ECB_encrypt(aes, block);
    eax_load_slot(out_slot, block);
}

static void eax_init_subkeys(const AES_ctx *aes) {
    eax_mem_reset();
    uint8_t zero[16] = {};
    AES_ECB_encrypt(aes, zero);
    eax_load_slot(0, zero);        // L = AES_K(0^128)
    eax_gf128_double(0, 1);        // B = 2*L
    eax_gf128_double(1, 2);        // P = 4*L
}

static void eax_encrypt(const uint8_t key[16],
                        const uint8_t *nonce, size_t nonce_len,
                        const uint8_t *hdr, size_t hdr_len,
                        const uint8_t *pt, uint8_t *ct, size_t len,
                        uint8_t tag[16]) {
    AES_ctx aes;
    AES_init_ctx(&aes, key);
    eax_init_subkeys(&aes);

    omac1_t(&aes, 0, nonce, nonce_len, 4); // N -> slot 4
    omac1_t(&aes, 1, hdr, hdr_len, 5);     // H -> slot 5

    uint8_t ctr_iv[16];
    eax_store_slot(4, ctr_iv);

    for (size_t i = 0; i < len; ++i) ct[i] = pt[i];
    AES_ctx ctr_ctx;
    AES_init_ctx_iv(&ctr_ctx, key, ctr_iv);
    AES_CTR_xcrypt_buffer(&ctr_ctx, ct, len);

    omac1_t(&aes, 2, ct, len, 6);          // C -> slot 6
    (void)eax_finalize_and_verify_tag(tag, 0);
}

static bool eax_decrypt(const uint8_t key[16],
                        const uint8_t *nonce, size_t nonce_len,
                        const uint8_t *hdr, size_t hdr_len,
                        const uint8_t *ct, uint8_t *pt, size_t len,
                        const uint8_t tag[16]) {
    AES_ctx aes;
    AES_init_ctx(&aes, key);
    eax_init_subkeys(&aes);

    omac1_t(&aes, 0, nonce, nonce_len, 4);
    omac1_t(&aes, 1, hdr, hdr_len, 5);
    omac1_t(&aes, 2, ct, len, 6);

    uint8_t tag_copy[16];
    for (int i = 0; i < 16; ++i) tag_copy[i] = tag[i];
    if (!eax_finalize_and_verify_tag(tag_copy, 1)) {
        return false;
    }

    uint8_t ctr_iv[16];
    eax_store_slot(4, ctr_iv);
    for (size_t i = 0; i < len; ++i) pt[i] = ct[i];
    AES_ctx ctr_ctx;
    AES_init_ctx_iv(&ctr_ctx, key, ctr_iv);
    AES_CTR_xcrypt_buffer(&ctr_ctx, pt, len);
    return true;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t digest = glorp_fnv1a64_init();
    uint64_t rng = 0x4541585F41455331ULL;

    const size_t sizes[] = {0, 1, 15, 16, 31, 64, 137, 512, 1024};
    uint8_t *pt = static_cast<uint8_t *>(glorp_malloc(1024));
    uint8_t *ct = static_cast<uint8_t *>(glorp_malloc(1024));
    uint8_t *dec = static_cast<uint8_t *>(glorp_malloc(1024));

    for (size_t round = 0; round < 3; ++round) {
        for (size_t si = 0; si < sizeof(sizes) / sizeof(sizes[0]); ++si) {
            const size_t len = sizes[si];
            const size_t hdr_len = (si * 13 + round * 7) % 49;
            const size_t nonce_len = 12 + (si & 3);

            uint8_t key[16];
            uint8_t nonce[16];
            uint8_t hdr[64];
            uint8_t tag[16];

            for (size_t i = 0; i < 16; ++i) key[i] = static_cast<uint8_t>(glorp_splitmix64(&rng));
            for (size_t i = 0; i < nonce_len; ++i) nonce[i] = static_cast<uint8_t>(glorp_splitmix64(&rng));
            for (size_t i = 0; i < hdr_len; ++i) hdr[i] = static_cast<uint8_t>(glorp_splitmix64(&rng));
            for (size_t i = 0; i < len; ++i) pt[i] = static_cast<uint8_t>(glorp_splitmix64(&rng));

            eax_encrypt(key, nonce, nonce_len, hdr, hdr_len, pt, ct, len, tag);
            bool ok = eax_decrypt(key, nonce, nonce_len, hdr, hdr_len, ct, dec, len, tag);
            if (!ok) __builtin_trap();
            for (size_t i = 0; i < len; ++i) {
                if (dec[i] != pt[i]) __builtin_trap();
            }

            // Verify tamper detection on tag/header/ciphertext
            uint8_t bad_tag[16];
            for (int i = 0; i < 16; ++i) bad_tag[i] = tag[i];
            bad_tag[si & 15] ^= 0x01;
            bool tampered = eax_decrypt(key, nonce, nonce_len, hdr, hdr_len, ct, dec, len, bad_tag);
            if (tampered) __builtin_trap();

            digest = glorp_fnv1a64_bytes(digest, ct, len);
            digest = glorp_fnv1a64_bytes(digest, tag, 16);
        }
    }

    return digest;
}
