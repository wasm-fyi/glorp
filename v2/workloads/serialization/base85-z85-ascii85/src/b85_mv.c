#include "b85_mv.h"
#include <wasm_simd128.h>

typedef struct {
    uint32_t value;
    uint32_t status; /* 0 = ok, 2 = invalid char, 3 = overflow */
} B85Quad;

__attribute__((noinline))
static B85Quad decode_quintuplet_mv(const uint8_t *chars, const int8_t *lut) {
    uint64_t acc = 0;
    for (int k = 0; k < 5; k++) {
        int32_t d = (int32_t)lut[chars[k]];
        if (d < 0) {
            return (B85Quad){ 0u, 2u };
        }
        acc = acc * 85ULL + (uint64_t)(uint32_t)d;
    }
    if (acc > 0xFFFFFFFFULL) {
        return (B85Quad){ 0u, 3u };
    }
    return (B85Quad){ (uint32_t)acc, 0u };
}

uint32_t b85_decode_quintuplet(uint8_t *chars, int8_t *lut, uint32_t *out_val) {
    B85Quad q = decode_quintuplet_mv(chars, lut);
    *out_val = q.value;
    return q.status;
}

void b85_copy_bytes(uint8_t *dst, uint8_t *src, size_t n) {
    size_t i = 0;
    while (i + 16 <= n) {
        v128_t v = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, v);
        i += 16;
    }
    if (i < n) {
        __builtin_memcpy(dst + i, src + i, n - i);
    }
}
