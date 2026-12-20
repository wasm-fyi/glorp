#include "glorp_shim.h"
#include "delaunay.hpp"
#include "lloyd.hpp"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

namespace {

inline void hash_double(XXH64_state_t* st, double v) {
    int64_t q = static_cast<int64_t>(floor(v * 65536.0 + 0.5));
    XXH64_update(st, &q, sizeof(q));
}

bool verify_voronoi_kat(DelaunayMesh* mesh) {
    // 4 symmetric square sites inside [0, 100] x [0, 100]:
    // Each Voronoi cell must be a 50x50 quadrant with area == 2500.0 and total area == 10000.0
    Vec2 sq_sites[4] = {
        {25.0, 25.0},
        {75.0, 25.0},
        {75.0, 75.0},
        {25.0, 75.0},
    };
    mesh->build(sq_sites, 4, 100.0, 100.0);

    double sum_area = 0.0;
    Poly2D cell{};
    for (int32_t i = 0; i < 4; i++) {
        mesh->extract_voronoi_cell(i, 100.0, 100.0, cell);
        double area = fabs(polygon_area(cell.pts, cell.count));
        if (fabs(area - 2500.0) > 1e-2) {
            return false;
        }
        sum_area += area;
    }
    return fabs(sum_area - 10000.0) <= 1e-2;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    DelaunayMesh* mesh = new DelaunayMesh();
    if (!mesh) return 0xDEAD0001ULL;

    if (!verify_voronoi_kat(mesh)) {
        return 0xDEAD0002ULL;
    }

    XXH64_state_t* hasher = XXH64_createState();
    XXH64_reset(hasher, 0x571BB0102D000007ULL);

    constexpr int32_t N_SITES = 72;
    Vec2* sites = static_cast<Vec2*>(glorp_malloc(sizeof(Vec2) * N_SITES));
    DensityGrid grid{};

    for (int scene = 0; scene < 2; scene++) {
        grid.init_scene(scene);
        init_stipple_sites(grid, sites, N_SITES, 0xA11CE5EEDULL + static_cast<uint64_t>(scene) * 97ULL);

        double prev_energy = 1e30;
        for (int iter = 0; iter < 8; iter++) {
            LloydStats st = lloyd_relax_step(grid, *mesh, sites, N_SITES);
            // Clipped Voronoi cells must tile the [0, 96]^2 domain (= 9216.0)
            if (fabs(st.total_cell_area - 9216.0) > 128.0) {
                return 0xDEAD0010ULL + static_cast<uint64_t>(iter);
            }
            if (iter > 0 && st.total_energy > prev_energy * 1.08) {
                // Guard against runaway geometric oscillation
                return 0xDEAD0020ULL + static_cast<uint64_t>(iter);
            }
            prev_energy = st.total_energy;

            hash_double(hasher, st.total_energy);
            hash_double(hasher, st.total_displacement);
            hash_double(hasher, st.total_cell_area);
        }

        for (int32_t i = 0; i < N_SITES; i++) {
            hash_double(hasher, sites[i].x);
            hash_double(hasher, sites[i].y);
        }
    }

    uint64_t digest = XXH64_digest(hasher);
    XXH64_freeState(hasher);
    return digest;
}
