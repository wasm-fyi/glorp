#include "quic.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }

static quicv2::QuicV2Engine g_engine;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    g_engine.reset();

    uint64_t acc = glorp_fnv1a64_init();
    for (uint32_t epoch = 0; epoch < 2; ++epoch) {
        g_engine.reset();
        for (uint32_t i = 0; i < quicv2::MAX_CONNS; ++i) {
            uint64_t seed = 0x6b3343cf00000001ULL ^
                            (static_cast<uint64_t>(epoch) * 0x9e3779b97f4a7c15ULL) ^
                            (static_cast<uint64_t>(i) * 0xbf58476d1ce4e5b9ULL);
            g_engine.run_full_session(i, seed);
        }
        acc = glorp_fnv1a64_u64(acc, g_engine.compute_digest());
    }
    return acc;
}
