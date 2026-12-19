#include "mac_grid.h"
#include "glorp_shim.h"
#include <math.h>

static uint32_t quant_scalar(float v) {
    if (v == 0.0f) v = 0.0f;
    if (v < -256.0f) v = -256.0f;
    if (v > 256.0f) v = 256.0f;
    return (uint32_t)(int32_t)(v * 4096.0f);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    int32_t *scratch = (int32_t *)glorp_malloc((size_t)(CELL_COUNT * 2) * sizeof(int32_t));
    uint64_t h = glorp_fnv1a64_init();

    /* Scenario 1: Circular cylinder at Re = 120 */
    MacGrid *cyl = mac_grid_create(OBST_CYLINDER, 120.0f);
    float max_enstrophy = 0.0f;
    float lift_abs_sum = 0.0f;

    for (uint32_t step = 0; step < 52; step++) {
        StepMetrics m = mac_step_ibm(cyl, step);
        if (m.wake_enstrophy > max_enstrophy) max_enstrophy = m.wake_enstrophy;
        lift_abs_sum += fabsf(m.lift_force);

        if ((step & 7u) == 7u) {
            h = glorp_fnv1a64_u64(h, (uint64_t)quant_scalar(m.drag_force) | ((uint64_t)quant_scalar(m.lift_force) << 32));
            h = glorp_fnv1a64_u64(h, (uint64_t)quant_scalar(m.wake_enstrophy));
        }
    }

    if (max_enstrophy < 0.05f || lift_abs_sum < 1e-4f) {
        return 0xDEAD1001ULL;
    }
    h = glorp_fnv1a64_u64(h, mac_quantize_simd_digest(cyl, scratch, 0x243f6a8885a308d3ULL));

    /* Scenario 2: Bluff bridge-deck section at Re = 150 */
    MacGrid *deck = mac_grid_create(OBST_BRIDGE_DECK, 150.0f);
    float deck_enstrophy = 0.0f;
    for (uint32_t step = 0; step < 44; step++) {
        StepMetrics m = mac_step_ibm(deck, step);
        if (m.wake_enstrophy > deck_enstrophy) deck_enstrophy = m.wake_enstrophy;

        if ((step & 7u) == 7u) {
            h = glorp_fnv1a64_u64(h, (uint64_t)quant_scalar(m.drag_force) | ((uint64_t)quant_scalar(m.lift_force) << 32));
            h = glorp_fnv1a64_u64(h, (uint64_t)quant_scalar(m.wake_enstrophy));
        }
    }

    if (deck_enstrophy < 0.05f) {
        return 0xDEAD2001ULL;
    }
    h = glorp_fnv1a64_u64(h, mac_quantize_simd_digest(deck, scratch, 0x9e3779b97f4a7c15ULL));

    return h;
}
