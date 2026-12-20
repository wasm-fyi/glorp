#include "friction.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = 0x524F4C4C53504932ULL; /* "ROLLSPI2" */

    h = run_scene_flat_stop(h);
    if ((h & 0xFFFF0000ULL) == 0xDEAD0000ULL) return h;

    h = run_scene_ramp_repose(h);
    if ((h & 0xFFFF0000ULL) == 0xDEAD0000ULL) return h;

    h = run_scene_billiards_logs(h);
    return h;
}
