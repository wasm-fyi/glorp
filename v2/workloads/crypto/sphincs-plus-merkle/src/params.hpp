#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>

namespace slh {

// NIST FIPS 205 SLH-DSA-SHAKE-128f parameters
static constexpr size_t N = 16;
static constexpr size_t H = 66;
static constexpr size_t D = 22;
static constexpr size_t H_PRIME = H / D; // 3 (8 leaves per XMSS tree)
static constexpr size_t A = 6;           // 64 leaves per FORS tree
static constexpr size_t K = 33;          // 33 FORS trees
static constexpr size_t LG_W = 4;
static constexpr size_t W = 16;
static constexpr size_t LEN1 = 2 * N;    // 32
static constexpr size_t LEN2 = 3;
static constexpr size_t LEN = LEN1 + LEN2; // 35

static constexpr size_t FORS_MSG_BYTES = (K * A + 7) / 8;         // 25
static constexpr size_t TREE_BYTES = (H - H_PRIME + 7) / 8;       // 8
static constexpr size_t LEAF_BYTES = (H_PRIME + 7) / 8;           // 1
static constexpr size_t M_DIGEST_LEN = FORS_MSG_BYTES + TREE_BYTES + LEAF_BYTES; // 34

static constexpr size_t PK_BYTES = 2 * N;                         // 32
static constexpr size_t SK_BYTES = 4 * N;                         // 64
static constexpr size_t FORS_SIG_BYTES = K * (1 + A) * N;       // 3696
static constexpr size_t HT_SIG_BYTES = D * (LEN + H_PRIME) * N;   // 13376
static constexpr size_t SIG_BYTES = N + FORS_SIG_BYTES + HT_SIG_BYTES; // 17088

enum class AdrsType : uint32_t {
    WOTS_HASH  = 0,
    WOTS_PK    = 1,
    TREE       = 2,
    FORS_TREE  = 3,
    FORS_ROOTS = 4,
    WOTS_PRF   = 5,
    FORS_PRF   = 6
};

struct Adrs {
    uint8_t bytes[32];

    void zero() {
        memset(bytes, 0, 32);
    }

    static void store_be32(uint8_t* p, uint32_t v) {
        p[0] = static_cast<uint8_t>(v >> 24);
        p[1] = static_cast<uint8_t>(v >> 16);
        p[2] = static_cast<uint8_t>(v >> 8);
        p[3] = static_cast<uint8_t>(v);
    }

    static void store_be64(uint8_t* p, uint64_t v) {
        for (int i = 0; i < 8; i++) {
            p[i] = static_cast<uint8_t>(v >> (56 - i * 8));
        }
    }

    void set_layer_address(uint32_t l) { store_be32(bytes + 0, l); }
    void set_tree_address(uint64_t t) {
        memset(bytes + 4, 0, 4);
        store_be64(bytes + 8, t);
    }
    void set_type_and_clear(AdrsType t) {
        store_be32(bytes + 16, static_cast<uint32_t>(t));
        memset(bytes + 20, 0, 12);
    }
    void set_key_pair_address(uint32_t i) { store_be32(bytes + 20, i); }
    void set_chain_address(uint32_t i)    { store_be32(bytes + 24, i); }
    void set_hash_address(uint32_t i)     { store_be32(bytes + 28, i); }
    void set_tree_height(uint32_t i)      { store_be32(bytes + 24, i); }
    void set_tree_index(uint32_t i)       { store_be32(bytes + 28, i); }
};

struct PublicKey {
    uint8_t seed[N];
    uint8_t root[N];
};

struct SecretKey {
    uint8_t sk_seed[N];
    uint8_t sk_prf[N];
    uint8_t pk_seed[N];
    uint8_t pk_root[N];
};

} // namespace slh
