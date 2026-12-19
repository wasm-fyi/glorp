#include "fors.hpp"
#include "wots.hpp"

namespace slh {

static void fors_sk_gen(const uint8_t* sk_seed, const uint8_t* pk_seed, const Adrs& adrs, uint32_t idx, uint8_t* out) {
    const TweakOps* ops = get_shake_tweak_ops();
    Adrs sk_adrs = adrs;
    sk_adrs.set_type_and_clear(AdrsType::FORS_PRF);
    sk_adrs.set_key_pair_address((adrs.bytes[20] << 24) | (adrs.bytes[21] << 16) | (adrs.bytes[22] << 8) | adrs.bytes[23]);
    sk_adrs.set_tree_index(idx);
    ops->prf_fn(pk_seed, sk_seed, sk_adrs, out);
}

static void fors_node(
    const uint8_t* sk_seed, uint32_t i, uint32_t z,
    const uint8_t* pk_seed, Adrs& adrs, uint8_t* out
) {
    const TweakOps* ops = get_shake_tweak_ops();
    if (z == 0) {
        uint8_t sk[N];
        fors_sk_gen(sk_seed, pk_seed, adrs, i, sk);
        adrs.set_tree_height(0);
        adrs.set_tree_index(i);
        ops->f(pk_seed, adrs, sk, out);
    } else {
        uint8_t lnode[N], rnode[N];
        fors_node(sk_seed, 2 * i, z - 1, pk_seed, adrs, lnode);
        fors_node(sk_seed, 2 * i + 1, z - 1, pk_seed, adrs, rnode);
        adrs.set_tree_height(z);
        adrs.set_tree_index(i);
        ops->h(pk_seed, adrs, lnode, rnode, out);
    }
}

void fors_sign(const uint8_t* md, const uint8_t* sk_seed, const uint8_t* pk_seed, Adrs& adrs, uint8_t* sig_out) {
    uint32_t indices[K];
    base_2b(md, A, indices, K);

    size_t pos = 0;
    for (uint32_t i = 0; i < K; i++) {
        uint32_t idx = (i << A) + indices[i];
        fors_sk_gen(sk_seed, pk_seed, adrs, idx, sig_out + pos);
        pos += N;
        for (uint32_t j = 0; j < A; j++) {
            uint32_t s = (indices[i] >> j) ^ 1u;
            fors_node(sk_seed, (i << (A - j)) + s, j, pk_seed, adrs, sig_out + pos);
            pos += N;
        }
    }
}

void fors_pk_from_sig(const uint8_t* sig, const uint8_t* md, const uint8_t* pk_seed, Adrs& adrs, uint8_t* pk_out) {
    const TweakOps* ops = get_shake_tweak_ops();
    uint32_t indices[K];
    base_2b(md, A, indices, K);

    uint8_t roots[K * N];
    size_t pos = 0;
    for (uint32_t i = 0; i < K; i++) {
        const uint8_t* sk = sig + pos;
        pos += N;
        uint8_t node[N];
        adrs.set_tree_height(0);
        adrs.set_tree_index((i << A) + indices[i]);
        ops->f(pk_seed, adrs, sk, node);

        const uint8_t* auth = sig + pos;
        pos += A * N;
        uint32_t cur_idx = (i << A) + indices[i];
        for (uint32_t j = 0; j < A; j++) {
            adrs.set_tree_height(j + 1);
            if (((indices[i] >> j) & 1u) == 0) {
                cur_idx = cur_idx / 2;
                adrs.set_tree_index(cur_idx);
                ops->h(pk_seed, adrs, node, auth + j * N, node);
            } else {
                cur_idx = (cur_idx - 1) / 2;
                adrs.set_tree_index(cur_idx);
                ops->h(pk_seed, adrs, auth + j * N, node, node);
            }
        }
        memcpy(roots + i * N, node, N);
    }

    Adrs roots_adrs = adrs;
    roots_adrs.set_type_and_clear(AdrsType::FORS_ROOTS);
    roots_adrs.set_key_pair_address((adrs.bytes[20] << 24) | (adrs.bytes[21] << 16) | (adrs.bytes[22] << 8) | adrs.bytes[23]);
    ops->tl(pk_seed, roots_adrs, roots, K, pk_out);
}

} // namespace slh
