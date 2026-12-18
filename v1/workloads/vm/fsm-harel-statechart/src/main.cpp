#include "charts.hpp"
#include "glorp_shim.h"

static harel::StatechartVM g_vm;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    uint64_t r1 = harel::run_media_player_chart(g_vm);
    if (r1 == 0ULL) return 0xDEAD0001ULL;
    h = glorp_fnv1a64_u64(h, r1);

    uint64_t r2 = harel::run_reactor_control_chart(g_vm);
    if (r2 == 0ULL) return 0xDEAD0002ULL;
    h = glorp_fnv1a64_u64(h, r2);

    return h;
}
