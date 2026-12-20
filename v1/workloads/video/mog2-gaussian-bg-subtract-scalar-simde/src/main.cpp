#include "glorp_shim.h"
#include "scene_gen.hpp"
#include "mog2.hpp"
#include "xxhash.h"
#include <stdint.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    float *frame = new float[FRAME_PIXELS * 4];
    uint8_t *mask = new uint8_t[FRAME_PIXELS];
    Mog2Subtractor mog2(FRAME_W, FRAME_H);

    uint64_t hash = 14695981039346656037ULL;

    for (int f = 0; f < NUM_FRAMES; ++f) {
        synthesize_foliage_frame(frame, f);
        float lr = (f < 6) ? (1.0f / static_cast<float>(f + 1)) : 0.04f;
        int fg_pixels = mog2.apply(frame, mask, lr);

        uint64_t frame_xxh = XXH64(mask, static_cast<size_t>(FRAME_PIXELS), static_cast<uint64_t>(f + 1));
        hash = glorp_fnv1a64_u64(hash, frame_xxh);
        hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(fg_pixels));
    }

    hash = glorp_fnv1a64_u64(hash, static_cast<uint64_t>(mog2.total_active_modes()));

    delete[] mask;
    delete[] frame;
    return hash;
}
