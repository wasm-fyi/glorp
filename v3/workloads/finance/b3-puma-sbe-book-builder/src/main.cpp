#include "gap_recovery.hpp"
#include "feed_gen.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    b3::FeedHandler *handler = new b3::FeedHandler();
    handler->init(b3::B3_SECURITY_IDS);
    b3::runExchangeFeedSimulation(*handler);
    uint64_t digest = handler->digestAll();
    delete handler;
    return digest;
}
