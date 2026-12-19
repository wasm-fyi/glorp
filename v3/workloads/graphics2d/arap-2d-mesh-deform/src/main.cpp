#include <stddef.h>
#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "arap.hpp"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t digest = glorp_fnv1a64_init();
    for (uint32_t s = 0; s < 4; ++s) {
        SpriteMesh mesh = build_sprite_mesh(s);
        if (!cholesky_factor(mesh)) {
            return 0;
        }
        // Run multi-keyframe animation poses reusing the pre-factored Cholesky matrix
        for (uint32_t kf = 0; kf < 3; ++kf) {
            if (kf > 0) {
                double scale = 1.0 + 0.25 * static_cast<double>(kf);
                for (size_t h = 1; h < mesh.handles.size(); ++h) {
                    double dx = mesh.handles[h].tx - mesh.rest[mesh.handles[h].vid].x;
                    double dy = mesh.handles[h].ty - mesh.rest[mesh.handles[h].vid].y;
                    mesh.handles[h].tx = mesh.rest[mesh.handles[h].vid].x + dx * scale * (kf == 2 ? -0.75 : 1.0);
                    mesh.handles[h].ty = mesh.rest[mesh.handles[h].vid].y + dy * scale;
                }
            }
            ArapStats st = run_arap_deform(mesh, 18);
            digest = glorp_fnv1a64_u64(digest, st.num_verts);
            digest = glorp_fnv1a64_u64(digest, st.num_tris);
            digest = glorp_fnv1a64_u64(digest, st.inverted_tris);
            digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(static_cast<int64_t>(st.final_energy * 100.0)));
            digest = glorp_fnv1a64_u64(digest, static_cast<uint64_t>(static_cast<int64_t>(st.area_ratio * 10000.0)));
            digest = glorp_fnv1a64_u64(digest, st.pos_hash);
        }
    }
    return XXH64(&digest, sizeof(digest), 0x20260001ULL);
}
