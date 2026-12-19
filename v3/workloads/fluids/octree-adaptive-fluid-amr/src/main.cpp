#include "amr_types.hpp"
#include "octree_mesh.hpp"
#include "poisson_solver.hpp"
#include "xxhash.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

namespace amr {

static int32_t quantize_f32(float v, float scale) {
    float s = v * scale;
    if (s > 1e9f) s = 1e9f;
    if (s < -1e9f) s = -1e9f;
    return static_cast<int32_t>(s);
}

static uint32_t run_amr_fluid_simulation() {
    OctreeMesh mesh;
    AmrPoissonSolver solver;

    mesh.allocate();
    solver.allocate();
    mesh.build_initial_scene(0.25f);

    SimDiagnostics diag{};
    diag.gc_tree_hash = 0x9e3779b97f4a7c15ULL;

    const uint32_t num_steps = 8;
    const float dt = 0.014f;

    for (uint32_t step = 0; step < num_steps; step++) {
        // 1. Assemble & pre-build WasmGC octree on step 0 so locate_batch has a live tree
        if (step == 0) {
            solver.compute_face_velocities_and_divergence(mesh);
            solver.assemble_symmetric_poisson(mesh);
            uint64_t gc_h0 = 0;
            diag.total_pcg_iters += solver.solve_pressure_pcg(mesh, 45, 1e-4f, 0, &gc_h0);
            diag.gc_tree_hash ^= gc_h0;
            diag.max_divergence = solver.project_velocities(mesh, dt);
        }

        // 2. Semi-Lagrangian RK2 advection using WasmGC octree locate_batch (`return_call_ref`)
        solver.advect_semi_lagrangian(mesh, dt);

        // 3. Reinitialize level set & dynamically adapt graded 2:1 octree every 2 steps
        solver.reinitialize_level_set(mesh, 3);
        if ((step & 1u) == 1u) {
            mesh.sample_to_fine_grid(solver.fine_phi, solver.fine_u, solver.fine_v, solver.fine_w);
            mesh.build_graded_octree_from_fields(
                solver.fine_phi, solver.fine_u, solver.fine_v, solver.fine_w, true
            );
        }

        // 4. Body forces (gravity + vortex splash impulse)
        solver.apply_body_forces(mesh, dt, step + 1);

        // 5. Face velocity averaging + finite-volume divergence across equal & T-junction faces
        solver.compute_face_velocities_and_divergence(mesh);

        // 6. Losasso-Gibou symmetric T-junction Poisson assembly + Gibou-Fedkiw ghost-fluid BCs
        solver.assemble_symmetric_poisson(mesh);

        // 7. WasmGC Gauss-Seidel pre-smoother + Relaxed-SIMD tail-call PCG solve
        uint64_t gc_h = 0;
        diag.total_pcg_iters += solver.solve_pressure_pcg(mesh, 55, 1e-4f, step + 1, &gc_h);
        diag.gc_tree_hash = (diag.gc_tree_hash * 1099511628211ULL) ^ gc_h;

        // 8. Incompressible velocity projection across equal & T-junction faces
        diag.max_divergence = solver.project_velocities(mesh, dt);
    }

    // Collect final AMR diagnostics & hash quantized leaf fields with vendored XXH64
    diag.total_nodes = mesh.node_count;
    diag.total_leaves = mesh.leaves.count;
    diag.tjunction_faces = mesh.tjunction_count;
    diag.liquid_leaves = 0;
    diag.total_kinetic_energy = 0.0f;

    int32_t* qbuf = static_cast<int32_t*>(glorp_malloc(sizeof(int32_t) * (mesh.leaves.count * 6 + 8)));
    uint32_t qidx = 0;
    for (uint32_t i = 0; i < mesh.leaves.count; i++) {
        if (mesh.leaves.cell_type[i] == 1u) {
            diag.liquid_leaves++;
            float vol = mesh.leaves.h[i] * mesh.leaves.h[i] * mesh.leaves.h[i];
            float v2 = mesh.leaves.u[i] * mesh.leaves.u[i]
                     + mesh.leaves.v[i] * mesh.leaves.v[i]
                     + mesh.leaves.w[i] * mesh.leaves.w[i];
            diag.total_kinetic_energy += 0.5f * vol * v2;
        }
        qbuf[qidx++] = static_cast<int32_t>(mesh.leaves.level[i]) | (static_cast<int32_t>(mesh.leaves.cell_type[i]) << 8);
        qbuf[qidx++] = quantize_f32(mesh.leaves.phi[i], 1024.0f);
        qbuf[qidx++] = quantize_f32(mesh.leaves.pressure[i], 512.0f);
        qbuf[qidx++] = quantize_f32(mesh.leaves.u[i], 512.0f);
        qbuf[qidx++] = quantize_f32(mesh.leaves.v[i], 512.0f);
        qbuf[qidx++] = quantize_f32(mesh.leaves.w[i], 512.0f);
    }

    qbuf[qidx++] = static_cast<int32_t>(diag.total_nodes);
    qbuf[qidx++] = static_cast<int32_t>(diag.total_leaves);
    qbuf[qidx++] = static_cast<int32_t>(diag.liquid_leaves);
    qbuf[qidx++] = static_cast<int32_t>(diag.tjunction_faces);
    qbuf[qidx++] = static_cast<int32_t>(diag.total_pcg_iters);
    qbuf[qidx++] = quantize_f32(diag.total_kinetic_energy, 4096.0f);
    qbuf[qidx++] = static_cast<int32_t>(diag.gc_tree_hash & 0xFFFFFFFFu);
    qbuf[qidx++] = static_cast<int32_t>(diag.gc_tree_hash >> 32);

    uint64_t digest = XXH64(qbuf, qidx * sizeof(int32_t), 0x4F43545245455633ULL);
    digest ^= diag.gc_tree_hash;
    return static_cast<uint32_t>(digest ^ (digest >> 32));
}

} // namespace amr

extern "C" uint32_t benchmark(void) {
    glorp_heap_reset();
    return amr::run_amr_fluid_simulation();
}
