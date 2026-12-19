#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"
#include "ring_mod.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    RingModulator *mod = new RingModulator();
    mod->init();
    RingModStats st = mod->process_suite();
    delete mod;

    if (st.clip_faults == 0 || st.rms_out <= 0.01f) {
        return 0ULL;
    }

    uint64_t h = st.checksum;
    h ^= static_cast<uint64_t>(st.clip_faults) * 0x9e3779b97f4a7c15ULL;
    h = (h ^ static_cast<uint64_t>(static_cast<int64_t>(st.rms_out * 10000.0f))) * 1099511628211ULL;
    h = (h ^ static_cast<uint64_t>(static_cast<int64_t>(st.high_band_energy * 10000.0f))) * 1099511628211ULL;
    return h;
}
