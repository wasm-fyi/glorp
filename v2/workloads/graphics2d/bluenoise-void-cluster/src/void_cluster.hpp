#ifndef VOID_CLUSTER_HPP
#define VOID_CLUSTER_HPP

#include <stdint.h>
#include <stddef.h>

namespace bluenoise {

static constexpr int TILE_W = 64;
static constexpr int TILE_H = 64;
static constexpr int TILE_N = TILE_W * TILE_H; // 4096

struct BlueNoiseContext {
    float* kernel;       // 64x64 toroidal Gaussian energy kernel (16-byte aligned)
    float* energy;       // 64x64 live Gaussian energy field
    float* init_energy;  // 64x64 initial pattern energy snapshot
    uint8_t* bin;        // 64x64 working binary pattern
    uint8_t* init_bin;   // 64x64 initial binary pattern
    uint16_t* rank;      // 64x64 final rank matrix [0..4095]
    uint8_t* dither8;    // 64x64 normalized 8-bit blue-noise threshold texture
};

void init_context(BlueNoiseContext* ctx, float sigma);
void build_initial_binary_pattern(BlueNoiseContext* ctx, int initial_ones, uint64_t seed);
void run_void_and_cluster(BlueNoiseContext* ctx, int initial_ones);
bool verify_rank_permutation(const BlueNoiseContext* ctx);

} // namespace bluenoise

#endif
