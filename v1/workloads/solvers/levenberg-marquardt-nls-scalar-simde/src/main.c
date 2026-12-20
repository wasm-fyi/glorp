#include "lm.h"
#include "glorp_shim.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t acc = glorp_fnv1a64_init();

    int e1 = run_bundle_adjustment(&acc);
    if (e1 != 0) return 0xDEAD0000ULL | (uint64_t)e1;

    int e2 = run_homography_calibration(&acc);
    if (e2 != 0) return 0xDEAD0000ULL | (uint64_t)e2;

    int e3 = run_coupled_sensor_fit(&acc);
    if (e3 != 0) return 0xDEAD0000ULL | (uint64_t)e3;

    uint64_t digest = XXH64(&acc, sizeof(acc), 0x9E3779B97F4A7C15ULL);
    return digest ^ acc;
}
