#include "programs.hpp"
#include "glorp_shim.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

static beam::BeamVM g_vm;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    uint64_t r1 = beam::run_ring_and_selective_receive(g_vm);
    if (r1 == 0ULL) return 0xDEAD0001ULL;
    h = glorp_fnv1a64_u64(h, r1);

    uint64_t r2 = beam::run_bitstring_pipeline(g_vm);
    if (r2 == 0ULL) return 0xDEAD0002ULL;
    h = glorp_fnv1a64_u64(h, r2);

    uint64_t r3 = beam::run_gc_closure_mapreduce(g_vm);
    if (r3 == 0ULL) return 0xDEAD0003ULL;
    h = glorp_fnv1a64_u64(h, r3);

    return h;
}
