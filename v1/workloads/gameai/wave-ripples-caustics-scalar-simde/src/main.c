#include "wave_sim.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

static int32_t clamp_q16(float v) {
    float scaled = v * 65536.0f;
    if (scaled > 2147483000.0f) return 2147483000;
    if (scaled < -2147483000.0f) return -2147483000;
    return (int32_t)scaled;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    WaveGrid grid;
    wave_grid_init(&grid);

    uint64_t rng = 0x5741564552495050ULL;
    uint64_t acc = 14695981039346656037ULL;

    /* Initial twin harmonic drop impulse */
    wave_add_ripple(&grid, 30, 32, 6.5f, 1.35f);
    wave_add_ripple(&grid, 92, 44, 5.5f, -1.10f);

    for (int step = 0; step < 96; step++) {
        /* Moving boat wake source */
        int wx = 20 + ((step * 5) % 88);
        int wy = 24 + (step / 2);
        if (wy < WAVE_H - 16) {
            wave_add_ripple(&grid, wx, wy, 3.2f, 0.42f);
        }

        /* Deterministic raindrop impulses */
        if ((step % 11) == 0) {
            rng = glorp_splitmix64(&rng);
            int rx = 16 + (int)(rng % (WAVE_W - 32));
            rng = glorp_splitmix64(&rng);
            int ry = 16 + (int)(rng % (WAVE_H - 32));
            float amp = ((rng & 1ULL) ? 0.85f : -0.75f);
            wave_add_ripple(&grid, rx, ry, 4.5f, amp);
        }

        wave_step(&grid, 0.36f);

        if ((step % 24) == 23) {
            wave_compute_normals_and_caustics(&grid, 6.0f);
            /* Quantize height, normals, and caustics into deterministic int32 stream for xxHash */
            int32_t *qbuf = (int32_t *)glorp_malloc((size_t)(WAVE_W * 4) * sizeof(int32_t));
            for (int y = 4; y < WAVE_H - 4; y += 2) {
                int p = 0;
                for (int x = 4; x < WAVE_W - 4; x += 2) {
                    int idx = y * WAVE_W + x;
                    qbuf[p++] = clamp_q16(grid.h_curr[idx]);
                    qbuf[p++] = clamp_q16(grid.nx[idx]);
                    qbuf[p++] = clamp_q16(grid.ny[idx]);
                    qbuf[p++] = clamp_q16(grid.caustic[idx]);
                }
                uint64_t h = XXH64(qbuf, (size_t)p * sizeof(int32_t), (uint64_t)step);
                acc = glorp_fnv1a64_u64(acc, h);
            }
            glorp_free(qbuf);
        }
    }

    return acc;
}
