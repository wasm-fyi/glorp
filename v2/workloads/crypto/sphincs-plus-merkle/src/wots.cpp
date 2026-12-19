#include "wots.hpp"

namespace slh {

void base_2b(const uint8_t* x, uint32_t b, uint32_t* out, size_t out_len) {
    size_t in_idx = 0;
    uint32_t bits = 0;
    uint32_t total = 0;
    uint32_t mask = (1u << b) - 1u;
    for (size_t i = 0; i < out_len; i++) {
        while (bits < b) {
            total = (total << 8) | x[in_idx++];
            bits += 8;
        }
        bits -= b;
        out[i] = (total >> bits) & mask;
    }
}

static void wots_chain(
    const uint8_t* x, uint32_t start, uint32_t steps,
    const uint8_t* pk_seed, Adrs& adrs, uint8_t* out
) {
    const TweakOps* ops = get_shake_tweak_ops();
    memcpy(out, x, N);
    for (uint32_t j = start; j < start + steps; j++) {
        adrs.set_hash_address(j);
        ops->f(pk_seed, adrs, out, out);
    }
}

static void wots_compute_msg_and_csum(const uint8_t* msg, uint32_t msg_digits[LEN]) {
    base_2b(msg, LG_W, msg_digits, LEN1);
    uint32_t csum = 0;
    for (size_t i = 0; i < LEN1; i++) {
        csum += (W - 1) - msg_digits[i];
    }
    csum <<= (8 - ((LEN2 * LG_W) & 7)) & 7;
    uint8_t csum_bytes[2];
    csum_bytes[0] = static_cast<uint8_t>(csum >> 8);
    csum_bytes[1] = static_cast<uint8_t>(csum);
    base_2b(csum_bytes, LG_W, msg_digits + LEN1, LEN2);
}

void wots_pk_gen(const uint8_t* sk_seed, const uint8_t* pk_seed, Adrs& adrs, uint8_t* pk_out) {
    const TweakOps* ops = get_shake_tweak_ops();
    Adrs sk_adrs = adrs;
    sk_adrs.set_type_and_clear(AdrsType::WOTS_PRF);
    sk_adrs.set_key_pair_address((adrs.bytes[20] << 24) | (adrs.bytes[21] << 16) | (adrs.bytes[22] << 8) | adrs.bytes[23]);

    uint8_t tmp[LEN * N];
    uint8_t sk_i[N];
    for (uint32_t i = 0; i < LEN; i++) {
        sk_adrs.set_chain_address(i);
        ops->prf_fn(pk_seed, sk_seed, sk_adrs, sk_i);
        adrs.set_chain_address(i);
        wots_chain(sk_i, 0, W - 1, pk_seed, adrs, tmp + i * N);
    }

    Adrs pk_adrs = adrs;
    pk_adrs.set_type_and_clear(AdrsType::WOTS_PK);
    pk_adrs.set_key_pair_address((adrs.bytes[20] << 24) | (adrs.bytes[21] << 16) | (adrs.bytes[22] << 8) | adrs.bytes[23]);
    ops->tl(pk_seed, pk_adrs, tmp, LEN, pk_out);
}

void wots_sign(const uint8_t* msg, const uint8_t* sk_seed, const uint8_t* pk_seed, Adrs& adrs, uint8_t* sig_out) {
    const TweakOps* ops = get_shake_tweak_ops();
    uint32_t msg_digits[LEN];
    wots_compute_msg_and_csum(msg, msg_digits);

    Adrs sk_adrs = adrs;
    sk_adrs.set_type_and_clear(AdrsType::WOTS_PRF);
    sk_adrs.set_key_pair_address((adrs.bytes[20] << 24) | (adrs.bytes[21] << 16) | (adrs.bytes[22] << 8) | adrs.bytes[23]);

    uint8_t sk_i[N];
    for (uint32_t i = 0; i < LEN; i++) {
        sk_adrs.set_chain_address(i);
        ops->prf_fn(pk_seed, sk_seed, sk_adrs, sk_i);
        adrs.set_chain_address(i);
        wots_chain(sk_i, 0, msg_digits[i], pk_seed, adrs, sig_out + i * N);
    }
}

void wots_pk_from_sig(const uint8_t* sig, const uint8_t* msg, const uint8_t* pk_seed, Adrs& adrs, uint8_t* pk_out) {
    const TweakOps* ops = get_shake_tweak_ops();
    uint32_t msg_digits[LEN];
    wots_compute_msg_and_csum(msg, msg_digits);

    uint8_t tmp[LEN * N];
    for (uint32_t i = 0; i < LEN; i++) {
        adrs.set_chain_address(i);
        wots_chain(sig + i * N, msg_digits[i], (W - 1) - msg_digits[i], pk_seed, adrs, tmp + i * N);
    }

    Adrs pk_adrs = adrs;
    pk_adrs.set_type_and_clear(AdrsType::WOTS_PK);
    pk_adrs.set_key_pair_address((adrs.bytes[20] << 24) | (adrs.bytes[21] << 16) | (adrs.bytes[22] << 8) | adrs.bytes[23]);
    ops->tl(pk_seed, pk_adrs, tmp, LEN, pk_out);
}

} // namespace slh
