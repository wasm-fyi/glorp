#include "glorp_shim.h"
#include "orca.h"
#include "xxhash.h"
#include <stdint.h>
#include <wasm_simd128.h>

uint64_t benchmark(void) {
    glorp_heap_reset();

    OrcaWorld *w = (OrcaWorld *)glorp_malloc(sizeof(OrcaWorld));
    orca_world_init(w);

    const float dt = 0.08f;
    const int steps = 90;

    int32_t qbuf[MAX_AGENTS * 4 + 4];
    uint64_t h = 0x9E3779B97F4A7C15ULL;

    for (int s = 0; s < steps; ++s) {
        orca_world_step(w, dt);
        if (s == 30 || s == 60 || s == steps - 1) {
            v128_t scale = wasm_f32x4_splat(10000.0f);
            for (int i = 0; i < w->num_agents; ++i) {
                float vals[4] = {
                    w->agents[i].pos.x,
                    w->agents[i].pos.y,
                    w->agents[i].vel.x,
                    w->agents[i].vel.y
                };
                v128_t vf = wasm_f32x4_mul(wasm_v128_load(vals), scale);
                v128_t vi = wasm_i32x4_trunc_sat_f32x4(vf);
                wasm_v128_store(&qbuf[i * 4], vi);
            }
            float min_cl[4] = {w->min_pair_clearance, (float)s, 0.0f, 0.0f};
            v128_t vmc = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(wasm_v128_load(min_cl), scale));
            wasm_v128_store(&qbuf[MAX_AGENTS * 4], vmc);
            h = XXH64(qbuf, sizeof(qbuf), h);
        }
    }

    return h;
}
