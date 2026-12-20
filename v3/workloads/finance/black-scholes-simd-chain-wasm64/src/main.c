#include "bs_simd.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    const size_t N = 1024;
    OptionChainSOA chain = bs_chain_alloc(N);
    uint64_t h = glorp_fnv1a64_init();

    /* Scenario 1: Balanced equity index chain */
    bs_chain_populate(&chain, 0x243F6A8885A308D3ULL, 450.0f, 0.02f, 0.045f);
    bs_chain_price_simd(&chain);
    h = bs_chain_verify_and_hash(&chain, h);

    /* Scenario 2: High-volatility stress regime */
    bs_chain_populate(&chain, 0x13198A2E03707344ULL, 100.0f, 0.35f, 0.015f);
    bs_chain_price_simd(&chain);
    h = bs_chain_verify_and_hash(&chain, h);

    /* Scenario 3: High-rate / low-vol carry regime */
    bs_chain_populate(&chain, 0xA4093822299F31D0ULL, 1250.0f, -0.06f, 0.065f);
    bs_chain_price_simd(&chain);
    h = bs_chain_verify_and_hash(&chain, h);

    /* Scenario 4: Extreme wings / short-dated gamma */
    bs_chain_populate(&chain, 0x082EFA98EC4E6C89ULL, 85.0f, 0.12f, 0.032f);
    bs_chain_price_simd(&chain);
    h = bs_chain_verify_and_hash(&chain, h);

    return h;
}
