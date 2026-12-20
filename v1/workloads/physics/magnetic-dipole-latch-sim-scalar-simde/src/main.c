#include "dipole.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = 0x4D41474449504F32ULL; /* "MAGDIPO2" */

    uint64_t h1 = run_scene_connector_latch(h);
    if ((h1 & 0xFFFF0000ULL) == 0xDEAD0000ULL) return h1;

    uint64_t h2 = run_scene_halbach_array(h1);
    if ((h2 & 0xFFFF0000ULL) == 0xDEAD0000ULL) return h2;

    uint64_t h3 = run_scene_dipole_cluster(h2);
    return h3;
}
