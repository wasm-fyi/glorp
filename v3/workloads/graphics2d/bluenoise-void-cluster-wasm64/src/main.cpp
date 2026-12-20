#include "glorp_shim.h"
#include "void_cluster.hpp"
#include "spectral_dither.hpp"

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    bluenoise::BlueNoiseContext ctx{};
    bluenoise::init_context(&ctx, 1.9f);

    constexpr int INITIAL_ONES = 410; // ~10% density seed
    bluenoise::build_initial_binary_pattern(&ctx, INITIAL_ONES, 0x424C55454E4F4953ULL);
    bluenoise::run_void_and_cluster(&ctx, INITIAL_ONES);

    if (!bluenoise::verify_rank_permutation(&ctx)) {
        return 0xDEAD0001ULL;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_bytes(h, ctx.rank, bluenoise::TILE_N * sizeof(uint16_t));
    h = glorp_fnv1a64_bytes(h, ctx.dither8, bluenoise::TILE_N * sizeof(uint8_t));
    h = glorp_fnv1a64_u64(h, bluenoise::evaluate_radial_spectrum(&ctx, 410));
    h = glorp_fnv1a64_u64(h, bluenoise::evaluate_radial_spectrum(&ctx, 2048));
    h = glorp_fnv1a64_u64(h, bluenoise::dither_test_image(&ctx));
    return h;
}
