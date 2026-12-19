#include "kuznyechik.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static bool verify_gost_kat(kuz::KuznyechikEngine &eng) {
    static const uint8_t key[32] = {
        0x88,0x99,0xaa,0xbb,0xcc,0xdd,0xee,0xff,0x00,0x11,0x22,0x33,0x44,0x55,0x66,0x77,
        0xfe,0xdc,0xba,0x98,0x76,0x54,0x32,0x10,0x01,0x23,0x45,0x67,0x89,0xab,0xcd,0xef
    };
    static const uint8_t pt[16] = {
        0x11,0x22,0x33,0x44,0x55,0x66,0x77,0x00,0xff,0xee,0xdd,0xcc,0xbb,0xaa,0x99,0x88
    };
    static const uint8_t exp_ct[16] = {
        0x7f,0x67,0x9d,0x90,0xbe,0xbc,0x24,0x30,0x5a,0x46,0x8d,0x42,0xb9,0xd4,0xed,0xcd
    };

    eng.set_key(key);

    uint8_t ct[16] = {};
    uint8_t dec[16] = {};
    if (!eng.encrypt_block(pt, ct)) return false;
    if (memcmp(ct, exp_ct, 16) != 0) return false;
    if (!eng.decrypt_block(ct, dec)) return false;
    if (memcmp(dec, pt, 16) != 0) return false;
    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    kuz_mm_reset();

    kuz::KuznyechikEngine eng;
    eng.init_tables();

    if (!verify_gost_kat(eng)) {
        return 0;
    }

    constexpr int kBlocks = 256;
    constexpr size_t kBytes = kBlocks * 16;
    uint8_t *plain = static_cast<uint8_t *>(glorp_malloc(kBytes));
    uint8_t *cipher = static_cast<uint8_t *>(glorp_malloc(kBytes));
    uint8_t *recovered = static_cast<uint8_t *>(glorp_malloc(kBytes));
    if (!plain || !cipher || !recovered) {
        return 0;
    }

    uint64_t rng = 0x123456789abcdef0ULL;
    for (size_t i = 0; i < kBytes; i += 8) {
        uint64_t w = glorp_splitmix64(&rng);
        memcpy(plain + i, &w, 8);
    }

    uint8_t session_key[32];
    for (int i = 0; i < 32; i += 8) {
        uint64_t w = glorp_splitmix64(&rng);
        memcpy(session_key + i, &w, 8);
    }
    eng.set_key(session_key);

    uint8_t iv[16] = {
        0x12,0x34,0x56,0x78,0x9a,0xbc,0xde,0xf0,
        0xff,0xff,0xff,0xff,0xff,0xff,0xff,0xf0
    };

    if (!eng.ctr_crypt(iv, plain, cipher, kBlocks)) {
        return 0;
    }
    if (!eng.ctr_crypt(iv, cipher, recovered, kBlocks)) {
        return 0;
    }
    if (memcmp(plain, recovered, kBytes) != 0) {
        return 0;
    }

    uint8_t mac_pt[16] = {};
    uint8_t mac_ct[16] = {};
    eng.cbc_mac(plain, kBlocks, mac_pt);
    eng.cbc_mac(cipher, kBlocks, mac_ct);

    uint64_t h = XXH64(cipher, kBytes, 0x9e3779b97f4a7c15ULL);
    h = XXH64(mac_pt, 16, h);
    return XXH64(mac_ct, 16, h);
}
