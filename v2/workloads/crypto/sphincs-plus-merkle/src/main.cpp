#include "glorp_shim.h"
#include "slh_dsa.hpp"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t rng = 0x514d5053504801ULL;
    uint64_t h = glorp_fnv1a64_init();

    uint8_t sk_seed[slh::N], sk_prf[slh::N], pk_seed[slh::N], opt_rand[slh::N];
    for (size_t i = 0; i < slh::N; i++) {
        sk_seed[i] = static_cast<uint8_t>(glorp_splitmix64(&rng) & 0xff);
        sk_prf[i]  = static_cast<uint8_t>(glorp_splitmix64(&rng) & 0xff);
        pk_seed[i] = static_cast<uint8_t>(glorp_splitmix64(&rng) & 0xff);
        opt_rand[i] = static_cast<uint8_t>(glorp_splitmix64(&rng) & 0xff);
    }

    slh::SecretKey sk;
    slh::PublicKey pk;
    slh::slh_keygen(sk_seed, sk_prf, pk_seed, sk, pk);
    h = glorp_fnv1a64_bytes(h, pk.root, slh::N);

    uint8_t* sig = static_cast<uint8_t*>(glorp_malloc(slh::SIG_BYTES));
    if (!sig) return 0xDEAD0001ULL;

    uint8_t msg[128];
    for (int round = 0; round < 2; round++) {
        size_t mlen = (round == 0) ? 32 : 128;
        for (size_t i = 0; i < mlen; i++) {
            msg[i] = static_cast<uint8_t>(glorp_splitmix64(&rng) & 0xff);
        }

        slh::slh_sign(msg, mlen, sk, opt_rand, sig);
        bool ok = slh::slh_verify(msg, mlen, sig, pk);
        if (!ok) return 0xDEAD0002ULL + static_cast<uint64_t>(round);

        // Compute saturating float-to-int bit-density metric across signature bytes
        uint32_t ones = 0;
        for (size_t i = 0; i < slh::SIG_BYTES; i++) {
            ones += static_cast<uint32_t>(__builtin_popcount(sig[i]));
        }
        double density = static_cast<double>(ones) / static_cast<double>(slh::SIG_BYTES * 8);
        int32_t scaled_density = __builtin_wasm_trunc_saturate_s_i32_f64(density * 10000.0);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(scaled_density));
        h = glorp_fnv1a64_bytes(h, sig, 256);
        h = glorp_fnv1a64_bytes(h, sig + slh::SIG_BYTES - 256, 256);

        // Tamper checks: message bit flip, FORS node flip, and HT auth flip must all fail
        msg[0] ^= 0x01;
        if (slh::slh_verify(msg, mlen, sig, pk)) return 0xDEAD0010ULL;
        msg[0] ^= 0x01;

        sig[slh::N + 17] ^= 0x80;
        if (slh::slh_verify(msg, mlen, sig, pk)) return 0xDEAD0011ULL;
        sig[slh::N + 17] ^= 0x80;

        sig[slh::SIG_BYTES - 33] ^= 0x04;
        if (slh::slh_verify(msg, mlen, sig, pk)) return 0xDEAD0012ULL;
        sig[slh::SIG_BYTES - 33] ^= 0x04;

        opt_rand[0] ^= sig[0];
    }

    return h;
}
