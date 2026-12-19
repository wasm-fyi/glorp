#include "glorp_shim.h"
#include "scene_schema.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = glorp_fnv1a64_init();
    /* 3 progressively larger FlatBuffers scene graphs exercising backward growth,
       XXH32 vtable deduplication, DAG sharing, sorted-key binary search,
       strict reference-types-dispatched verification, and in-place scalar/struct mutation. */
    acc = glorp_fnv1a64_u64(acc, run_scene_flatbuffer_round(1ULL, 180u, 24u));
    acc = glorp_fnv1a64_u64(acc, run_scene_flatbuffer_round(2ULL, 320u, 36u));
    acc = glorp_fnv1a64_u64(acc, run_scene_flatbuffer_round(3ULL, 420u, 48u));
    return acc;
}
