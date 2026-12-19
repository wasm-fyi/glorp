#include "poisson_solver.hpp"
#include <wasm_simd128.h>

namespace amr {

void AmrPoissonSolver::allocate() {
    mat.row_ptr  = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * (MAX_LEAVES + 1)));
    mat.col_idx  = static_cast<int32_t*>(glorp_malloc(sizeof(int32_t) * MAX_CSR_NNZ));
    mat.values   = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_CSR_NNZ));
    mat.inv_diag = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    mat.n = 0;
    mat.nnz = 0;

    r   = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    z   = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    p   = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    ap  = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));
    rhs = static_cast<float*>(glorp_malloc(sizeof(float) * MAX_LEAVES));

    size_t fine_n = static_cast<size_t>(FINE_RES) * FINE_RES * FINE_RES;
    fine_phi = static_cast<float*>(glorp_malloc(sizeof(float) * fine_n));
    fine_u   = static_cast<float*>(glorp_malloc(sizeof(float) * fine_n));
    fine_v   = static_cast<float*>(glorp_malloc(sizeof(float) * fine_n));
    fine_w   = static_cast<float*>(glorp_malloc(sizeof(float) * fine_n));
}

// Relaxed-SIMD horizontal sum for v128 f32x4
static inline float hsum_f32x4(v128_t v) {
    float tmp[4];
    wasm_v128_store(tmp, v);
    return (tmp[0] + tmp[1]) + (tmp[2] + tmp[3]);
}

// Relaxed-SIMD dot product using wasm_f32x4_relaxed_madd
static float simd_dot(const float* a, const float* b, uint32_t n) {
    v128_t acc0 = wasm_f32x4_splat(0.0f);
    v128_t acc1 = wasm_f32x4_splat(0.0f);
    uint32_t i = 0;
    for (; i + 8 <= n; i += 8) {
        v128_t a0 = wasm_v128_load(a + i);
        v128_t b0 = wasm_v128_load(b + i);
        v128_t a1 = wasm_v128_load(a + i + 4);
        v128_t b1 = wasm_v128_load(b + i + 4);
        acc0 = wasm_f32x4_relaxed_madd(a0, b0, acc0);
        acc1 = wasm_f32x4_relaxed_madd(a1, b1, acc1);
    }
    float sum = hsum_f32x4(wasm_f32x4_add(acc0, acc1));
    for (; i < n; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

// Relaxed-SIMD axpy: dst[i] = dst[i] + alpha * src[i]
static void simd_axpy(float* dst, const float* src, float alpha, uint32_t n) {
    v128_t va = wasm_f32x4_splat(alpha);
    uint32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vd = wasm_v128_load(dst + i);
        v128_t vs = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, wasm_f32x4_relaxed_madd(va, vs, vd));
    }
    for (; i < n; i++) {
        dst[i] += alpha * src[i];
    }
}

// Relaxed-SIMD Jacobi precondition + dot(r, z)
static float simd_precond_dot(const float* r, const float* inv_d, float* z, uint32_t n) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    uint32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vr = wasm_v128_load(r + i);
        v128_t vd = wasm_v128_load(inv_d + i);
        v128_t vz = wasm_f32x4_mul(vr, vd);
        wasm_v128_store(z + i, vz);
        acc = wasm_f32x4_relaxed_madd(vr, vz, acc);
    }
    float sum = hsum_f32x4(acc);
    for (; i < n; i++) {
        float zi = r[i] * inv_d[i];
        z[i] = zi;
        sum += r[i] * zi;
    }
    return sum;
}

// Relaxed-SIMD p = z + beta * p
static void simd_xpay(float* p, const float* z, float beta, uint32_t n) {
    v128_t vb = wasm_f32x4_splat(beta);
    uint32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t vp = wasm_v128_load(p + i);
        v128_t vz = wasm_v128_load(z + i);
        wasm_v128_store(p + i, wasm_f32x4_relaxed_madd(vb, vp, vz));
    }
    for (; i < n; i++) {
        p[i] = z[i] + beta * p[i];
    }
}

static void csr_spmv(const CsrMatrix& m, const float* x, float* y) {
    const uint32_t n = m.n;
    const uint32_t* rp = m.row_ptr;
    const int32_t* ci = m.col_idx;
    const float* val = m.values;
    for (uint32_t row = 0; row < n; row++) {
        uint32_t start = rp[row];
        uint32_t end = rp[row + 1];
        float acc = 0.0f;
        for (uint32_t k = start; k < end; k++) {
            acc += val[k] * x[ci[k]];
        }
        y[row] = acc;
    }
}

struct PcgState {
    const CsrMatrix* mat;
    float* x;
    float* r;
    float* z;
    float* p;
    float* ap;
    float rz;
    float tol2;
    uint32_t max_iters;
};

// Tail-recursive Krylov iteration using Wasm 3.0 musttail (`return_call`)
static uint32_t pcg_tail_step(PcgState* st, uint32_t iter) {
    const uint32_t n = st->mat->n;
    if (iter >= st->max_iters || st->rz <= st->tol2) {
        return iter;
    }
    csr_spmv(*st->mat, st->p, st->ap);
    float pap = simd_dot(st->p, st->ap, n);
    if (pap <= 1e-18f) {
        return iter;
    }
    float alpha = st->rz / pap;
    simd_axpy(st->x, st->p, alpha, n);
    simd_axpy(st->r, st->ap, -alpha, n);

    float rz_new = simd_precond_dot(st->r, st->mat->inv_diag, st->z, n);
    if (rz_new <= st->tol2) {
        return iter + 1;
    }
    float beta = rz_new / st->rz;
    simd_xpay(st->p, st->z, beta, n);
    st->rz = rz_new;

    __attribute__((musttail)) return pcg_tail_step(st, iter + 1);
}

void AmrPoissonSolver::advect_semi_lagrangian(OctreeMesh& mesh, float dt) {
    const uint32_t n = mesh.leaves.count;
    float* qxyz = mesh.query_xyz;
    int32_t* qout = mesh.query_leaves;

    // 1. Midpoint RK2 backtracking positions for every leaf cell
    for (uint32_t i = 0; i < n; i++) {
        float x = mesh.leaves.cx[i];
        float y = mesh.leaves.cy[i];
        float z = mesh.leaves.cz[i];
        float u = mesh.leaves.u[i];
        float v = mesh.leaves.v[i];
        float w = mesh.leaves.w[i];

        float mx = clampf(x - 0.5f * dt * u, 0.002f, 0.998f);
        float my = clampf(y - 0.5f * dt * v, 0.002f, 0.998f);
        float mz = clampf(z - 0.5f * dt * w, 0.002f, 0.998f);
        qxyz[i * 3 + 0] = mx;
        qxyz[i * 3 + 1] = my;
        qxyz[i * 3 + 2] = mz;
    }

    // Batch point-location inside the live WasmGC octree (`return_call` descent)
    gc_octree_locate_batch(qxyz, n, qout);

    // 2. Full RK2 step using midpoint velocities located via WasmGC octree
    for (uint32_t i = 0; i < n; i++) {
        int32_t mid = qout[i];
        if (mid < 0 || static_cast<uint32_t>(mid) >= n) mid = static_cast<int32_t>(i);
        float bx = clampf(mesh.leaves.cx[i] - dt * mesh.leaves.u[mid], 0.002f, 0.998f);
        float by = clampf(mesh.leaves.cy[i] - dt * mesh.leaves.v[mid], 0.002f, 0.998f);
        float bz = clampf(mesh.leaves.cz[i] - dt * mesh.leaves.w[mid], 0.002f, 0.998f);
        qxyz[i * 3 + 0] = bx;
        qxyz[i * 3 + 1] = by;
        qxyz[i * 3 + 2] = bz;
    }

    gc_octree_locate_batch(qxyz, n, qout);

    // 3. Interpolate velocity & level-set from backtracked cells (with local gradient correction)
    for (uint32_t i = 0; i < n; i++) {
        if (mesh.leaves.cell_type[i] == 2u) {
            mesh.leaves.u_next[i] = 0.0f;
            mesh.leaves.v_next[i] = 0.0f;
            mesh.leaves.w_next[i] = 0.0f;
            mesh.leaves.phi_next[i] = mesh.leaves.phi[i];
            continue;
        }
        int32_t src = qout[i];
        if (src < 0 || static_cast<uint32_t>(src) >= n) src = static_cast<int32_t>(i);

        // Blend backtracked sample with a 2-point stencil along offset to reduce numerical diffusion
        float bx = qxyz[i * 3 + 0];
        float by = qxyz[i * 3 + 1];
        float bz = qxyz[i * 3 + 2];
        float dx = bx - mesh.leaves.cx[src];
        float dy = by - mesh.leaves.cy[src];
        float dz = bz - mesh.leaves.cz[src];
        float h = mesh.leaves.h[src];
        int32_t nbr = mesh.find_leaf_cpu(
            bx + (dx >= 0.0f ? 0.5f * h : -0.5f * h),
            by + (dy >= 0.0f ? 0.5f * h : -0.5f * h),
            bz + (dz >= 0.0f ? 0.5f * h : -0.5f * h)
        );
        if (nbr < 0) nbr = src;
        float dist = sqrtf(dx * dx + dy * dy + dz * dz);
        float blend = clampf(dist / (h * 1.4142135f), 0.0f, 0.5f);

        mesh.leaves.u_next[i] = lerpf(mesh.leaves.u[src], mesh.leaves.u[nbr], blend);
        mesh.leaves.v_next[i] = lerpf(mesh.leaves.v[src], mesh.leaves.v[nbr], blend);
        mesh.leaves.w_next[i] = lerpf(mesh.leaves.w[src], mesh.leaves.w[nbr], blend);
        mesh.leaves.phi_next[i] = lerpf(mesh.leaves.phi[src], mesh.leaves.phi[nbr], blend);
    }

    for (uint32_t i = 0; i < n; i++) {
        mesh.leaves.u[i] = mesh.leaves.u_next[i];
        mesh.leaves.v[i] = mesh.leaves.v_next[i];
        mesh.leaves.w[i] = mesh.leaves.w_next[i];
        mesh.leaves.phi[i] = mesh.leaves.phi_next[i];
        if (mesh.leaves.cell_type[i] != 2u) {
            mesh.leaves.cell_type[i] = (mesh.leaves.phi[i] < 0.0f) ? 1u : 0u;
        }
    }
}

void AmrPoissonSolver::apply_body_forces(OctreeMesh& mesh, float dt, uint32_t step) {
    const float gravity = -9.81f;
    const float swirl = 0.65f * (1.0f - 0.08f * static_cast<float>(step));
    const uint32_t n = mesh.leaves.count;
    for (uint32_t i = 0; i < n; i++) {
        if (mesh.leaves.cell_type[i] == 2u) {
            mesh.leaves.u[i] = mesh.leaves.v[i] = mesh.leaves.w[i] = 0.0f;
            continue;
        }
        if (mesh.leaves.cell_type[i] == 1u) {
            mesh.leaves.v[i] += gravity * dt;
            // Subtle vortex impulse around pillar to excite fine AMR splash scales
            float rx = mesh.leaves.cx[i] - 0.50f;
            float rz = mesh.leaves.cz[i] - 0.50f;
            mesh.leaves.u[i] += (-rz * swirl) * dt;
            mesh.leaves.w[i] += ( rx * swirl) * dt;
        } else {
            // Damp air velocities gently
            mesh.leaves.u[i] *= 0.92f;
            mesh.leaves.v[i] *= 0.92f;
            mesh.leaves.w[i] *= 0.92f;
        }
    }
}

void AmrPoissonSolver::compute_face_velocities_and_divergence(OctreeMesh& mesh) {
    const uint32_t n = mesh.leaves.count;
    for (uint32_t i = 0; i < n; i++) {
        mesh.leaves.div[i] = 0.0f;
    }

    for (uint32_t fi = 0; fi < mesh.face_count; fi++) {
        AmrFace& f = mesh.faces[fi];
        int32_t a = f.cell_a;
        int32_t b = f.cell_b;

        if (f.is_boundary || b < 0) {
            // No-penetration wall boundary: u_n = 0
            f.vel_n = 0.0f;
            continue;
        }
        uint8_t ta = mesh.leaves.cell_type[a];
        uint8_t tb = mesh.leaves.cell_type[b];
        if (ta == 2u || tb == 2u) {
            // Solid obstacle boundary: no-slip normal velocity = 0
            f.vel_n = 0.0f;
            continue;
        }

        // Distance-weighted interpolation across equal-level or 2:1 T-junction face
        float ha = mesh.leaves.h[a];
        float hb = mesh.leaves.h[b];
        float wa = hb / (ha + hb);
        float wb = ha / (ha + hb);

        float va = (f.axis == AXIS_X) ? mesh.leaves.u[a]
                 : (f.axis == AXIS_Y) ? mesh.leaves.v[a] : mesh.leaves.w[a];
        float vb = (f.axis == AXIS_X) ? mesh.leaves.u[b]
                 : (f.axis == AXIS_Y) ? mesh.leaves.v[b] : mesh.leaves.w[b];

        // Normal points from cell_a -> cell_b (+axis if dir_sign==1, else -axis)
        float sgn = f.dir_sign ? 1.0f : -1.0f;
        float un = (wa * va + wb * vb) * sgn;
        f.vel_n = un;

        // Finite-volume flux: div(a) += u_n * Area, div(b) -= u_n * Area
        float flux = un * f.area;
        mesh.leaves.div[a] += flux;
        mesh.leaves.div[b] -= flux;
    }
}

void AmrPoissonSolver::assemble_symmetric_poisson(const OctreeMesh& mesh) {
    const uint32_t n = mesh.leaves.count;
    mat.n = n;

    // Step 1: Count non-zeros per row (1 diagonal + liquid-liquid neighbors)
    uint32_t* counts = mat.row_ptr;
    for (uint32_t i = 0; i <= n; i++) counts[i] = 0;
    for (uint32_t i = 0; i < n; i++) {
        mesh.leaves.diag[i] = 0.0f;
        rhs[i] = 0.0f;
        counts[i + 1] = 1; // Always reserve diagonal slot
    }

    for (uint32_t fi = 0; fi < mesh.face_count; fi++) {
        const AmrFace& f = mesh.faces[fi];
        if (f.is_boundary || f.cell_b < 0) continue;
        int32_t a = f.cell_a;
        int32_t b = f.cell_b;
        uint8_t ta = mesh.leaves.cell_type[a];
        uint8_t tb = mesh.leaves.cell_type[b];
        if (ta == 2u || tb == 2u) continue; // Solid Neumann: zero flux

        if (ta == 1u && tb == 1u) {
            // Liquid-liquid face: symmetric off-diagonal coupling -g_f
            counts[a + 1]++;
            counts[b + 1]++;
            mesh.leaves.diag[a] += f.conductance;
            mesh.leaves.diag[b] += f.conductance;
        } else if (ta == 1u && tb == 0u) {
            // Gibou-Fedkiw second-order ghost-fluid free-surface Dirichlet (p_air = 0)
            float pa = mesh.leaves.phi[a];
            float pb = mesh.leaves.phi[b];
            float theta = clampf(-pa / (pb - pa + 1e-6f), 0.15f, 1.0f);
            mesh.leaves.diag[a] += f.conductance / theta;
        } else if (ta == 0u && tb == 1u) {
            float pa = mesh.leaves.phi[a];
            float pb = mesh.leaves.phi[b];
            float theta = clampf(-pb / (pa - pb + 1e-6f), 0.15f, 1.0f);
            mesh.leaves.diag[b] += f.conductance / theta;
        }
    }

    // Prefix sum to form CSR row_ptr
    for (uint32_t i = 1; i <= n; i++) {
        counts[i] += counts[i - 1];
    }
    mat.nnz = counts[n];

    // Step 2: Fill CSR rows (diagonal at slot 0 of each row)
    uint32_t* write_cursor = reinterpret_cast<uint32_t*>(ap); // temporary cursor buffer
    for (uint32_t i = 0; i < n; i++) {
        uint32_t pos = mat.row_ptr[i];
        float d = mesh.leaves.diag[i];
        if (mesh.leaves.cell_type[i] == 1u && d > 1e-12f) {
            // Tiny Tikhonov regularization for completely enclosed liquid pockets
            d += 1e-6f * mesh.leaves.h[i];
            mesh.leaves.diag[i] = d;
            mat.col_idx[pos] = static_cast<int32_t>(i);
            mat.values[pos]  = d;
            mat.inv_diag[i]  = 1.0f / d;
            rhs[i] = -mesh.leaves.div[i]; // A * p = -div(u*)
        } else {
            // Air or solid cell: trivial identity row 1 * p = 0
            mesh.leaves.diag[i] = 1.0f;
            mat.col_idx[pos] = static_cast<int32_t>(i);
            mat.values[pos]  = 1.0f;
            mat.inv_diag[i]  = 1.0f;
            rhs[i] = 0.0f;
        }
        write_cursor[i] = pos + 1;
    }

    for (uint32_t fi = 0; fi < mesh.face_count; fi++) {
        const AmrFace& f = mesh.faces[fi];
        if (f.is_boundary || f.cell_b < 0) continue;
        int32_t a = f.cell_a;
        int32_t b = f.cell_b;
        if (mesh.leaves.cell_type[a] == 1u && mesh.leaves.cell_type[b] == 1u) {
            uint32_t pa = write_cursor[a]++;
            mat.col_idx[pa] = b;
            mat.values[pa]  = -f.conductance;

            uint32_t pb = write_cursor[b]++;
            mat.col_idx[pb] = a;
            mat.values[pb]  = -f.conductance;
        }
    }
}

uint32_t AmrPoissonSolver::solve_pressure_pcg(
    OctreeMesh& mesh,
    uint32_t max_iters,
    float tol,
    uint32_t step,
    uint64_t* out_gc_hash
) {
    const uint32_t n = mat.n;

    // Zero initial pressure guess
    for (uint32_t i = 0; i < n; i++) {
        mesh.leaves.pressure[i] = 0.0f;
    }

    // Build WasmGC octree + T-junction stencil graph and run 3 sweeps of WasmGC
    // damped Gauss-Seidel pre-smoothing (uses GC structs, arrays, call_ref, return_call_ref!)
    uint32_t gc_edge_count = 0;
    uint32_t gc_node_count = mesh.prepare_gc_descriptors(&gc_edge_count);
    uint64_t gc_h = gc_octree_build_and_smooth(
        mesh.gc_nodes,
        gc_node_count,
        mesh.gc_edges,
        gc_edge_count,
        mesh.leaves.pressure,
        n,
        3u,
        0x51A7u ^ (step * 2654435761u)
    );
    *out_gc_hash = gc_h;

    // Compute initial residual r = rhs - A * p_init
    csr_spmv(mat, mesh.leaves.pressure, ap);
    for (uint32_t i = 0; i < n; i++) {
        r[i] = rhs[i] - ap[i];
    }

    float rz0 = simd_precond_dot(r, mat.inv_diag, z, n);
    for (uint32_t i = 0; i < n; i++) {
        p[i] = z[i];
    }

    PcgState st;
    st.mat = &mat;
    st.x   = mesh.leaves.pressure;
    st.r   = r;
    st.z   = z;
    st.p   = p;
    st.ap  = ap;
    st.rz  = rz0;
    st.tol2 = tol * tol * maxf(1.0f, rz0);
    st.max_iters = max_iters;

    return pcg_tail_step(&st, 0);
}

float AmrPoissonSolver::project_velocities(OctreeMesh& mesh, float dt) {
    (void)dt; // Pressure p is already scaled by dt / rho in A * p = -div(u*)
    const uint32_t n = mesh.leaves.count;

    // Accumulate pressure gradient onto cell-centered velocities from all faces
    for (uint32_t i = 0; i < n; i++) {
        mesh.leaves.u_next[i] = 0.0f;
        mesh.leaves.v_next[i] = 0.0f;
        mesh.leaves.w_next[i] = 0.0f;
        mesh.leaves.div[i] = 0.0f;
    }

    for (uint32_t fi = 0; fi < mesh.face_count; fi++) {
        AmrFace& f = mesh.faces[fi];
        if (f.is_boundary || f.cell_b < 0) continue;
        int32_t a = f.cell_a;
        int32_t b = f.cell_b;
        uint8_t ta = mesh.leaves.cell_type[a];
        uint8_t tb = mesh.leaves.cell_type[b];
        if (ta == 2u || tb == 2u) continue;

        float grad_p = 0.0f;
        float dist = 0.5f * (mesh.leaves.h[a] + mesh.leaves.h[b]);
        if (ta == 1u && tb == 1u) {
            grad_p = (mesh.leaves.pressure[b] - mesh.leaves.pressure[a]) / dist;
        } else if (ta == 1u && tb == 0u) {
            float theta = clampf(-mesh.leaves.phi[a] / (mesh.leaves.phi[b] - mesh.leaves.phi[a] + 1e-6f), 0.15f, 1.0f);
            grad_p = (0.0f - mesh.leaves.pressure[a]) / (dist * theta);
        } else if (ta == 0u && tb == 1u) {
            float theta = clampf(-mesh.leaves.phi[b] / (mesh.leaves.phi[a] - mesh.leaves.phi[b] + 1e-6f), 0.15f, 1.0f);
            grad_p = (mesh.leaves.pressure[b] - 0.0f) / (dist * theta);
        }

        // Update normal face velocity to enforce incompressibility
        f.vel_n -= grad_p;

        // Post-projection residual divergence check
        float flux = f.vel_n * f.area;
        mesh.leaves.div[a] += flux;
        mesh.leaves.div[b] -= flux;

        // Volume-weighted pressure impulse back to cell-centered velocities
        float sgn = f.dir_sign ? 1.0f : -1.0f;
        float delta_v = -grad_p * sgn * f.area;
        float inv_vol_a = 1.0f / (mesh.leaves.h[a] * mesh.leaves.h[a] * mesh.leaves.h[a]);
        float inv_vol_b = 1.0f / (mesh.leaves.h[b] * mesh.leaves.h[b] * mesh.leaves.h[b]);

        if (f.axis == AXIS_X) {
            mesh.leaves.u_next[a] += delta_v * 0.5f * mesh.leaves.h[a] * inv_vol_a;
            mesh.leaves.u_next[b] += delta_v * 0.5f * mesh.leaves.h[b] * inv_vol_b;
        } else if (f.axis == AXIS_Y) {
            mesh.leaves.v_next[a] += delta_v * 0.5f * mesh.leaves.h[a] * inv_vol_a;
            mesh.leaves.v_next[b] += delta_v * 0.5f * mesh.leaves.h[b] * inv_vol_b;
        } else {
            mesh.leaves.w_next[a] += delta_v * 0.5f * mesh.leaves.h[a] * inv_vol_a;
            mesh.leaves.w_next[b] += delta_v * 0.5f * mesh.leaves.h[b] * inv_vol_b;
        }
    }

    float max_div = 0.0f;
    for (uint32_t i = 0; i < n; i++) {
        if (mesh.leaves.cell_type[i] == 1u) {
            mesh.leaves.u[i] += mesh.leaves.u_next[i];
            mesh.leaves.v[i] += mesh.leaves.v_next[i];
            mesh.leaves.w[i] += mesh.leaves.w_next[i];
            float dabs = fabsf(mesh.leaves.div[i]);
            if (dabs > max_div) max_div = dabs;
        }
    }
    return max_div;
}

void AmrPoissonSolver::reinitialize_level_set(OctreeMesh& mesh, uint32_t sweeps) {
    // Iterative Godunov-like Eikonal reinitialization across graded octree faces
    const uint32_t n = mesh.leaves.count;
    for (uint32_t s = 0; s < sweeps; s++) {
        for (uint32_t i = 0; i < n; i++) {
            mesh.leaves.phi_next[i] = mesh.leaves.phi[i];
        }
        for (uint32_t fi = 0; fi < mesh.face_count; fi++) {
            const AmrFace& f = mesh.faces[fi];
            if (f.is_boundary || f.cell_b < 0) continue;
            int32_t a = f.cell_a;
            int32_t b = f.cell_b;
            float dist = 0.5f * (mesh.leaves.h[a] + mesh.leaves.h[b]);
            float pa = mesh.leaves.phi[a];
            float pb = mesh.leaves.phi[b];
            // Propagate signed distance from interface-crossing pairs outward
            if (pa > 0.0f && pb >= 0.0f) {
                float cand_a = pb + dist;
                float cand_b = pa + dist;
                if (cand_a < mesh.leaves.phi_next[a]) mesh.leaves.phi_next[a] = cand_a;
                if (cand_b < mesh.leaves.phi_next[b]) mesh.leaves.phi_next[b] = cand_b;
            } else if (pa < 0.0f && pb <= 0.0f) {
                float cand_a = pb - dist;
                float cand_b = pa - dist;
                if (cand_a > mesh.leaves.phi_next[a]) mesh.leaves.phi_next[a] = cand_a;
                if (cand_b > mesh.leaves.phi_next[b]) mesh.leaves.phi_next[b] = cand_b;
            }
        }
        for (uint32_t i = 0; i < n; i++) {
            mesh.leaves.phi[i] = 0.5f * (mesh.leaves.phi[i] + mesh.leaves.phi_next[i]);
        }
    }
}

} // namespace amr
