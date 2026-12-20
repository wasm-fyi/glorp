#include "glorp_shim.h"
#include "meshoptimizer.h"
#include "xxhash.h"
#include "mesh_gen.hpp"
#include "geodesic.hpp"

#include <stdint.h>

void *operator new(size_t size) { return glorp_malloc(size); }
void *operator new[](size_t size) { return glorp_malloc(size); }
void operator delete(void *ptr) noexcept { glorp_free(ptr); }
void operator delete[](void *ptr) noexcept { glorp_free(ptr); }
void operator delete(void *ptr, size_t) noexcept { glorp_free(ptr); }
void operator delete[](void *ptr, size_t) noexcept { glorp_free(ptr); }

static void hash_mesh_geodesic(XXH64_state_t *state, const CsrMeshGraph &mesh, const GeodesicResult &res) {
    uint32_t meta[7] = {
        mesh.vertex_count,
        mesh.index_count,
        mesh.edge_count,
        res.farthest_vertex,
        res.relaxed_edges,
        res.path_hops,
        res.relaxation_violations
    };
    XXH64_update(state, meta, sizeof(meta));
    uint64_t q_max = static_cast<uint64_t>(res.max_distance * 10000.0f + 0.5f);
    uint64_t q_path = static_cast<uint64_t>(res.path_length * 10000.0f + 0.5f);
    XXH64_update(state, &q_max, sizeof(q_max));
    XXH64_update(state, &q_path, sizeof(q_path));
    XXH64_update(state, res.landmarks, res.landmark_count * sizeof(uint32_t));
    XXH64_update(state, res.parents, mesh.vertex_count * sizeof(uint32_t));

    // Hash quantized FPS distances (65536-scale fixed point for strict cross-engine determinism)
    for (uint32_t i = 0; i < mesh.vertex_count; ++i) {
        uint32_t qd = static_cast<uint32_t>(res.distances[i] * 65536.0f + 0.5f);
        XXH64_update(state, &qd, sizeof(qd));
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    meshopt_setAllocator(glorp_malloc, glorp_free);

    XXH64_state_t *state = XXH64_createState();
    XXH64_reset(state, 0x47454F4445534943ULL);

    CsrMeshGraph torus = build_torus_mesh(48, 32);
    GeodesicResult torus_geo = solve_geodesic_fps(torus, 17, 6);
    hash_mesh_geodesic(state, torus, torus_geo);

    CsrMeshGraph terrain = build_terrain_mesh(48);
    GeodesicResult terrain_geo = solve_geodesic_fps(terrain, 588, 6);
    hash_mesh_geodesic(state, terrain, terrain_geo);

    uint64_t digest = XXH64_digest(state);
    XXH64_freeState(state);
    return digest;
}
