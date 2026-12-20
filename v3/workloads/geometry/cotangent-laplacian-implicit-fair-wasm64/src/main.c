#include "glorp_shim.h"
#include "mesh.h"
#include "laplacian.h"
#include "cg_solver.h"
#include "xxhash.h"

static uint64_t quantize_f64(double v) {
    int64_t q = (int64_t)(v * 1000.0);
    return (uint64_t)q;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    // Case 1: Subdivided icosphere (642 verts, 1280 tris), 4 implicit curvature flow steps
    TriMesh *ico = mesh_build_icosphere_subdiv(3, 101ULL, 0.07);
    double ico_vol0 = mesh_compute_volume(ico);
    CotanCSR *ico_csr = cotan_csr_alloc(ico);
    double prev_energy = 1e30;
    for (int step = 0; step < 4; step++) {
        cotan_csr_assemble(ico_csr, ico, 0.25);
        double e = cotan_dirichlet_energy(ico_csr, ico);
        if (e > prev_energy * 1.0001) return 0xDEAD1000ULL | (uint64_t)step;
        prev_energy = e;
        CGStats st = implicit_fair_step(ico_csr, ico, 200, 1e-8);
        mesh_rescale_volume(ico, ico_vol0);
        h = glorp_fnv1a64_u64(h, (uint64_t)st.total_cg_iters);
        h = glorp_fnv1a64_u64(h, quantize_f64(e));
    }
    h = glorp_fnv1a64_u64(h, XXH64(ico->vx, (size_t)ico->num_verts * sizeof(double), 1));
    h = glorp_fnv1a64_u64(h, XXH64(ico->vy, (size_t)ico->num_verts * sizeof(double), 2));
    h = glorp_fnv1a64_u64(h, XXH64(ico->vz, (size_t)ico->num_verts * sizeof(double), 3));

    // Case 2: Irregular torus (32 x 24 = 768 verts, 1536 tris), 4 implicit steps
    TriMesh *torus = mesh_build_noisy_torus(32, 24, 2026ULL, 0.35);
    double tor_vol0 = mesh_compute_volume(torus);
    CotanCSR *tor_csr = cotan_csr_alloc(torus);
    for (int step = 0; step < 4; step++) {
        cotan_csr_assemble(tor_csr, torus, 0.35);
        double e = cotan_dirichlet_energy(tor_csr, torus);
        CGStats st = implicit_fair_step(tor_csr, torus, 200, 1e-8);
        mesh_rescale_volume(torus, tor_vol0);
        h = glorp_fnv1a64_u64(h, (uint64_t)st.total_cg_iters);
        h = glorp_fnv1a64_u64(h, quantize_f64(e));
    }
    h = glorp_fnv1a64_u64(h, quantize_f64(mesh_compute_surface_area(torus)));

    // Case 3: Open noisy saddle patch (28 x 28 = 784 verts, 1458 tris) with fixed boundary
    TriMesh *grid = mesh_build_open_saddle_grid(28, 28, 777ULL, 0.5);
    CotanCSR *grid_csr = cotan_csr_alloc(grid);
    double grid_e0 = 0.0;
    for (int step = 0; step < 4; step++) {
        cotan_csr_assemble(grid_csr, grid, 0.40);
        double e = cotan_dirichlet_energy(grid_csr, grid);
        if (step == 0) grid_e0 = e;
        CGStats st = implicit_fair_step(grid_csr, grid, 200, 1e-8);
        h = glorp_fnv1a64_u64(h, (uint64_t)st.total_cg_iters);
        h = glorp_fnv1a64_u64(h, quantize_f64(e));
    }
    double grid_e_end = cotan_dirichlet_energy(grid_csr, grid);
    if (grid_e_end >= grid_e0) return 0xDEAD3000ULL;

    h = glorp_fnv1a64_u64(h, (uint64_t)ico_csr->nnz);
    h = glorp_fnv1a64_u64(h, (uint64_t)tor_csr->nnz);
    h = glorp_fnv1a64_u64(h, (uint64_t)grid_csr->nnz);
    return h;
}
