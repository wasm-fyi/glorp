#ifndef POISSON_SOLVER_HPP
#define POISSON_SOLVER_HPP

#include "amr_types.hpp"
#include "octree_mesh.hpp"

namespace amr {

class AmrPoissonSolver {
public:
    CsrMatrix mat;

    // PCG workspace vectors
    float* r;
    float* z;
    float* p;
    float* ap;
    float* rhs;

    // Scratch fine grid for dynamic remeshing across timesteps
    float* fine_phi;
    float* fine_u;
    float* fine_v;
    float* fine_w;

    void allocate();

    // Advect velocities & level-set via semi-Lagrangian backtracking using WasmGC octree locate_batch
    void advect_semi_lagrangian(OctreeMesh& mesh, float dt);

    // Apply gravity, splashing swirl, and vorticity confinement forces
    void apply_body_forces(OctreeMesh& mesh, float dt, uint32_t step);

    // Compute face-averaged velocities and divergence across equal & T-junction faces
    void compute_face_velocities_and_divergence(OctreeMesh& mesh);

    // Assemble symmetric Losasso-Gibou T-junction Poisson matrix with Gibou-Fedkiw ghost-fluid BCs
    void assemble_symmetric_poisson(const OctreeMesh& mesh);

    // Solve A * p = b using WasmGC pre-smoother + Relaxed-SIMD tail-call PCG
    uint32_t solve_pressure_pcg(
        OctreeMesh& mesh,
        uint32_t max_iters,
        float tol,
        uint32_t step,
        uint64_t* out_gc_hash
    );

    // Project face & cell-centered velocities by subtracting grad(p) across T-junctions
    float project_velocities(OctreeMesh& mesh, float dt);

    // Reinitialize liquid level-set phi toward signed distance on graded octree
    void reinitialize_level_set(OctreeMesh& mesh, uint32_t sweeps);
};

} // namespace amr

#endif // POISSON_SOLVER_HPP
