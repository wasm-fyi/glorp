#include "feed_sim.hpp"
#include "glorp_shim.h"
#include <stddef.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();
    for (uint32_t venue = 0; venue < 3; venue++) {
        uint64_t vh = l3::run_exchange_simulation(venue, 0x4c335f4558434841ULL);
        h = glorp_fnv1a64_u64(h, vh);
    }
    return h;
}
