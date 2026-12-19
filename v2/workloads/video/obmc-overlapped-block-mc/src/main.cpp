#include "glorp_shim.h"
#include "motion_search.hpp"
#include "obmc_blender.hpp"
#include "xxhash.h"
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void *p) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    constexpr int PIXELS = VID_W * VID_H;
    uint8_t *ref_luma  = new uint8_t[PIXELS];
    uint8_t *cur_luma  = new uint8_t[PIXELS];
    uint8_t *mc_out    = new uint8_t[PIXELS];
    uint8_t *obmc_out  = new uint8_t[PIXELS];
    MotionVector *mv_grid = new MotionVector[GRID_W * GRID_H];

    ObmcBlender blender;
    uint64_t hash = 14695981039346656037ULL;

    for (int pair = 0; pair < 3; ++pair) {
        synthesize_motion_pair(ref_luma, cur_luma, pair);
        estimate_block_motion(ref_luma, cur_luma, mv_grid);
        int64_t sse_gain = blender.blend_frame(ref_luma, cur_luma, mv_grid, mc_out, obmc_out);

        uint64_t frame_hash = XXH64(obmc_out, static_cast<size_t>(PIXELS), static_cast<uint64_t>(pair + 1));
        uint64_t mv_hash    = XXH64(mv_grid, static_cast<size_t>(GRID_W * GRID_H) * sizeof(MotionVector), 0x9e3779b97f4a7c15ULL);
        hash = glorp_fnv1a64_u64(hash, frame_hash);
        hash = glorp_fnv1a64_u64(hash, mv_hash);
        hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(sse_gain));
    }

    delete[] mv_grid;
    delete[] obmc_out;
    delete[] mc_out;
    delete[] cur_luma;
    delete[] ref_luma;
    return hash;
}
