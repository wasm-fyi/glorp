#include "obj_mtl.hpp"
#include "glorp_shim.h"
#include "meshoptimizer.h"
#include "xxhash.h"
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    meshopt_setAllocator(glorp_malloc, glorp_free);

    char *obj_buf = nullptr;
    char *mtl_buf = nullptr;
    size_t obj_len = 0;
    size_t mtl_len = 0;
    synthesize_obj_mtl_corpus(&obj_buf, &obj_len, &mtl_buf, &mtl_len);

    ParsedObjScene scene{};
    if (!parse_mtl_buffer(mtl_buf, mtl_len, &scene)) return 0;
    if (!parse_obj_buffer(obj_buf, obj_len, &scene)) return 0;

    uint64_t tbn_sig = deduplicate_and_build_tbn(&scene);

    uint64_t h = XXH64(scene.materials, scene.material_count * sizeof(MtlMaterial), 0x4F424A31ULL ^ tbn_sig);
    h = XXH64(scene.spans, scene.span_count * sizeof(MaterialSpan), h);
    h = XXH64(scene.indexed_verts, scene.indexed_vert_count * sizeof(ObjVertex), h);
    h = XXH64(scene.indices, scene.index_count * sizeof(uint32_t), h);
    return h;
}
