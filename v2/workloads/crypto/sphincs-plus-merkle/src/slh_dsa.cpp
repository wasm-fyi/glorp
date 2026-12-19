#include "slh_dsa.hpp"
#include "shake256.hpp"
#include "fors.hpp"
#include "hypertree.hpp"

namespace slh {

static void parse_digest(const uint8_t digest[M_DIGEST_LEN], const uint8_t*& md, uint64_t& idx_tree, uint32_t& idx_leaf) {
    md = digest;
    const uint8_t* tmp_tree = digest + FORS_MSG_BYTES;
    const uint8_t* tmp_leaf = tmp_tree + TREE_BYTES;

    uint64_t t = 0;
    for (size_t i = 0; i < TREE_BYTES; i++) {
        t = (t << 8) | tmp_tree[i];
    }
    idx_tree = t & ((1ULL << (H - H_PRIME)) - 1ULL);

    uint32_t l = 0;
    for (size_t i = 0; i < LEAF_BYTES; i++) {
        l = (l << 8) | tmp_leaf[i];
    }
    idx_leaf = l & ((1u << H_PRIME) - 1u);
}

void slh_keygen(const uint8_t* sk_seed, const uint8_t* sk_prf, const uint8_t* pk_seed, SecretKey& sk, PublicKey& pk) {
    memcpy(sk.sk_seed, sk_seed, N);
    memcpy(sk.sk_prf, sk_prf, N);
    memcpy(sk.pk_seed, pk_seed, N);
    memcpy(pk.seed, pk_seed, N);

    Adrs adrs;
    adrs.zero();
    adrs.set_layer_address(D - 1);
    xmss_node(sk.sk_seed, 0, H_PRIME, sk.pk_seed, adrs, pk.root);
    memcpy(sk.pk_root, pk.root, N);
}

void slh_sign(const uint8_t* msg, size_t msg_len, const SecretKey& sk, const uint8_t* opt_rand, uint8_t* sig_out) {
    uint8_t* r = sig_out;
    prf_msg(sk.sk_prf, opt_rand ? opt_rand : sk.pk_seed, msg, msg_len, r);

    uint8_t digest[M_DIGEST_LEN];
    h_msg(r, sk.pk_seed, sk.pk_root, msg, msg_len, digest, M_DIGEST_LEN);

    const uint8_t* md = nullptr;
    uint64_t idx_tree = 0;
    uint32_t idx_leaf = 0;
    parse_digest(digest, md, idx_tree, idx_leaf);

    Adrs adrs;
    adrs.zero();
    adrs.set_tree_address(idx_tree);
    adrs.set_type_and_clear(AdrsType::FORS_TREE);
    adrs.set_key_pair_address(idx_leaf);

    uint8_t* sig_fors = sig_out + N;
    fors_sign(md, sk.sk_seed, sk.pk_seed, adrs, sig_fors);

    uint8_t pk_fors[N];
    fors_pk_from_sig(sig_fors, md, sk.pk_seed, adrs, pk_fors);

    uint8_t* sig_ht = sig_fors + FORS_SIG_BYTES;
    ht_sign(pk_fors, sk.sk_seed, sk.pk_seed, idx_tree, idx_leaf, sig_ht);
}

bool slh_verify(const uint8_t* msg, size_t msg_len, const uint8_t* sig, const PublicKey& pk) {
    const uint8_t* r = sig;
    const uint8_t* sig_fors = sig + N;
    const uint8_t* sig_ht = sig_fors + FORS_SIG_BYTES;

    uint8_t digest[M_DIGEST_LEN];
    h_msg(r, pk.seed, pk.root, msg, msg_len, digest, M_DIGEST_LEN);

    const uint8_t* md = nullptr;
    uint64_t idx_tree = 0;
    uint32_t idx_leaf = 0;
    parse_digest(digest, md, idx_tree, idx_leaf);

    Adrs adrs;
    adrs.zero();
    adrs.set_tree_address(idx_tree);
    adrs.set_type_and_clear(AdrsType::FORS_TREE);
    adrs.set_key_pair_address(idx_leaf);

    uint8_t pk_fors[N];
    fors_pk_from_sig(sig_fors, md, pk.seed, adrs, pk_fors);

    return ht_verify(pk_fors, sig_ht, pk.seed, idx_tree, idx_leaf, pk.root);
}

} // namespace slh
