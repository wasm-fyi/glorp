#include "pssmlt.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

#define QOI_IMPLEMENTATION
#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#include "qoi.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    mlt::Scene scene;
    mlt::build_keyhole_caustic_scene(&scene);

    mlt::RenderResult res = mlt::run_pssmlt(scene, 72, 54);

    qoi_desc desc{};
    desc.width = res.width;
    desc.height = res.height;
    desc.channels = 4;
    desc.colorspace = QOI_SRGB;
    int qoi_len = 0;
    void* qoi_buf = qoi_encode(res.rgba, &desc, &qoi_len);

    XXH64_state_t* st = XXH64_createState();
    XXH64_reset(st, 0x4D4C545F50535333ULL);
    XXH64_update(st, res.rgba, (size_t)res.width * res.height * 4);
    if (qoi_buf && qoi_len > 0) {
        XXH64_update(st, qoi_buf, (size_t)qoi_len);
    }
    XXH64_update(st, &res.stats, sizeof(res.stats));
    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);

    return digest;
}
