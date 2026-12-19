#include "hypertree.hpp"
#include "wots.hpp"
#include "shake256.hpp"

namespace slh {

void xmss_node(const uint8_t* sk_seed, uint32_t i, uint32_t z, const uint8_t* pk_seed, Adrs& adrs, uint8_t* out) {
    const TweakOps* ops = get_shake_tweak_ops();
    if (z == 0) {
        adrs.set_type_and_clear(AdrsType::WOTS_HASH);
        adrs.set_key_pair_address(i);
        wots_pk_gen(sk_seed, pk_seed, adrs, out);
    } else {
        uint8_t lnode[N], rnode[N];
        xmss_node(sk_seed, 2 * i, z - 1, pk_seed, adrs, lnode);
        xmss_node(sk_seed, 2 * i + 1, z - 1, pk_seed, adrs, rnode);
        adrs.set_type_and_clear(AdrsType::TREE);
        adrs.set_tree_height(z);
        adrs.set_tree_index(i);
        ops->h(pk_seed, adrs, lnode, rnode, out);
    }
}

static void xmss_sign(const uint8_t* msg, const uint8_t* sk_seed, uint32_t idx, const uint8_t* pk_seed, Adrs& adrs, uint8_t* sig_out) {
    adrs.set_type_and_clear(AdrsType::WOTS_HASH);
    adrs.set_key_pair_address(idx);
    wots_sign(msg, sk_seed, pk_seed, adrs, sig_out);

    uint8_t* auth = sig_out + LEN * N;
    for (uint32_t j = 0; j < H_PRIME; j++) {
        uint32_t k = (idx >> j) ^ 1u;
        xmss_node(sk_seed, k, j, pk_seed, adrs, auth + j * N);
    }
}

static void xmss_pk_from_sig(uint32_t idx, const uint8_t* sig, const uint8_t* msg, const uint8_t* pk_seed, Adrs& adrs, uint8_t* out) {
    const TweakOps* ops = get_shake_tweak_ops();
    adrs.set_type_and_clear(AdrsType::WOTS_HASH);
    adrs.set_key_pair_address(idx);

    uint8_t node[N];
    wots_pk_from_sig(sig, msg, pk_seed, adrs, node);

    const uint8_t* auth = sig + LEN * N;
    adrs.set_type_and_clear(AdrsType::TREE);
    uint32_t cur = idx;
    for (uint32_t j = 0; j < H_PRIME; j++) {
        adrs.set_tree_height(j + 1);
        if (((idx >> j) & 1u) == 0) {
            cur = cur / 2;
            adrs.set_tree_index(cur);
            ops->h(pk_seed, adrs, node, auth + j * N, node);
        } else {
            cur = (cur - 1) / 2;
            adrs.set_tree_index(cur);
            ops->h(pk_seed, adrs, auth + j * N, node, node);
        }
    }
    memcpy(out, node, N);
}

void ht_sign(const uint8_t* msg, const uint8_t* sk_seed, const uint8_t* pk_seed, uint64_t idx_tree, uint32_t idx_leaf, uint8_t* sig_out) {
    Adrs adrs;
    adrs.zero();
    adrs.set_tree_address(idx_tree);

    constexpr size_t XMSS_SIG_BYTES = (LEN + H_PRIME) * N;
    xmss_sign(msg, sk_seed, idx_leaf, pk_seed, adrs, sig_out);

    uint8_t root[N];
    xmss_pk_from_sig(idx_leaf, sig_out, msg, pk_seed, adrs, root);

    for (uint32_t j = 1; j < D; j++) {
        idx_leaf = static_cast<uint32_t>(idx_tree & ((1ULL << H_PRIME) - 1ULL));
        idx_tree >>= H_PRIME;
        adrs.set_layer_address(j);
        adrs.set_tree_address(idx_tree);
        uint8_t* layer_sig = sig_out + j * XMSS_SIG_BYTES;
        xmss_sign(root, sk_seed, idx_leaf, pk_seed, adrs, layer_sig);
        if (j < D - 1) {
            xmss_pk_from_sig(idx_leaf, layer_sig, root, pk_seed, adrs, root);
        }
    }
}

bool ht_verify(const uint8_t* msg, const uint8_t* sig, const uint8_t* pk_seed, uint64_t idx_tree, uint32_t idx_leaf, const uint8_t* pk_root) {
    Adrs adrs;
    adrs.zero();
    adrs.set_tree_address(idx_tree);

    constexpr size_t XMSS_SIG_BYTES = (LEN + H_PRIME) * N;
    uint8_t node[N];
    xmss_pk_from_sig(idx_leaf, sig, msg, pk_seed, adrs, node);

    for (uint32_t j = 1; j < D; j++) {
        idx_leaf = static_cast<uint32_t>(idx_tree & ((1ULL << H_PRIME) - 1ULL));
        idx_tree >>= H_PRIME;
        adrs.set_layer_address(j);
        adrs.set_tree_address(idx_tree);
        xmss_pk_from_sig(idx_leaf, sig + j * XMSS_SIG_BYTES, node, pk_seed, adrs, node);
    }

    uint8_t diff = 0;
    for (size_t i = 0; i < N; i++) {
        diff |= node[i] ^ pk_root[i];
    }
    return diff == 0;
}

} // namespace slh
