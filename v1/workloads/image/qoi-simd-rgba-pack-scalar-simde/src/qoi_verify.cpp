#include "simd_pixel.hpp"
#include "glorp_shim.h"

#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

bool verify_qoi_with_upstream(
    const uint8_t* qoi_bytes,
    size_t qoi_len,
    const uint8_t* expected_rgba,
    int w,
    int h
) {
    qoi_desc desc{};
    void* decoded = qoi_decode(qoi_bytes, static_cast<int>(qoi_len), &desc, 4);
    if (!decoded) return false;
    if (static_cast<int>(desc.width) != w || static_cast<int>(desc.height) != h || desc.channels != 4) {
        QOI_FREE(decoded);
        return false;
    }

    const uint8_t* dec_bytes = static_cast<const uint8_t*>(decoded);
    size_t total = static_cast<size_t>(w) * static_cast<size_t>(h) * 4u;
    bool ok = true;
    for (size_t i = 0; i < total; ++i) {
        if (dec_bytes[i] != expected_rgba[i]) {
            ok = false;
            break;
        }
    }
    QOI_FREE(decoded);
    return ok;
}
