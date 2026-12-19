#ifndef ROD_HPP
#define ROD_HPP

#include <stddef.h>
#include <stdint.h>
#include <math.h>
#include <wasm_simd128.h>

extern "C" {
void glorp_heap_reset(void);
void *glorp_malloc(size_t size);
void glorp_free(void *ptr);

void rod_bank_reset(void);
void rod_bank_store_frame(int32_t slot, const double *u_ptr, const double *t_ptr, double theta, double kb_norm);
void rod_bank_commit_snapshot(int32_t step, int32_t n_verts, double total_e, double tw, double wr);
uint64_t rod_bank_digest(void);
}

struct Vec3 {
    double x, y, z;
};

static inline Vec3 v3(double x, double y, double z) { return Vec3{x, y, z}; }
static inline Vec3 v_add(Vec3 a, Vec3 b) { return Vec3{a.x + b.x, a.y + b.y, a.z + b.z}; }
static inline Vec3 v_sub(Vec3 a, Vec3 b) { return Vec3{a.x - b.x, a.y - b.y, a.z - b.z}; }
static inline Vec3 v_scale(Vec3 a, double s) { return Vec3{a.x * s, a.y * s, a.z * s}; }
static inline double v_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline Vec3 v_cross(Vec3 a, Vec3 b) {
    return Vec3{
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}
static inline double v_norm2(Vec3 a) { return v_dot(a, a); }
static inline double v_norm(Vec3 a) { return sqrt(v_norm2(a)); }
static inline Vec3 v_normed(Vec3 a) {
    double n = v_norm(a);
    return (n > 1e-15) ? v_scale(a, 1.0 / n) : Vec3{1.0, 0.0, 0.0};
}

struct RodParams {
    double ks;         // stretching stiffness
    double kb1;        // bending stiffness along m1
    double kb2;        // bending stiffness along m2
    double kt;         // twisting stiffness
    double radius;     // self-contact exclusion radius
    double k_contact;  // excluded-volume stiffness
    double mass_per_len;
    double damping;
    bool closed;
};

struct RodState {
    int n_verts;
    int n_edges;
    bool closed;
    RodParams params;

    Vec3 *pos;
    Vec3 *vel;
    Vec3 *prev_pos;
    double *theta;       // edge twist angles [n_edges]
    double *rest_len;    // rest edge lengths [n_edges]
    double *voronoi_len; // dual vertex voronoi lengths [n_verts]

    // Parallel-transported Bishop reference frames on edges [n_edges]
    Vec3 *ref_u;
    Vec3 *ref_v;
    Vec3 *tangent;
    Vec3 *m1;
    Vec3 *m2;
    double *ref_twist;   // Bishop holonomy angle per vertex [n_verts]
    Vec3 *kb;            // curvature binormal per vertex [n_verts]

    // Clamped boundary conditions
    bool *pinned;        // [n_verts]
    Vec3 *pin_pos;       // [n_verts]
    bool *pin_theta;     // [n_edges]
    double *pin_theta_v; // [n_edges]

    // Solver scratch (allocated in glorp heap)
    int n_dof;           // 3 * n_verts + n_edges
    double *grad;        // [n_dof]
    double *step;        // [n_dof]
    double *cand_pos_buf;// [3 * n_verts + n_edges]
    double *hess_band;   // banded matrix [(bw + 1) * n_dof]
    int bw;              // half-bandwidth
};

RodState *rod_create(int n_verts, bool closed, const RodParams &params);
Vec3 parallel_transport(Vec3 u, Vec3 t_from, Vec3 t_to);
void rod_init_bishop_frames(RodState *rod);
void rod_update_bishop_frames(RodState *rod);
double rod_compute_twist_and_writhe(const RodState *rod, double *out_tw, double *out_wr);
double rod_compute_energy_and_grad(RodState *rod, double dt, bool dynamic_term, double *out_grad);
int rod_newton_step(RodState *rod, double dt, int max_iters, double tol);
double simd_dot_f64(const double *a, const double *b, int n);
void simd_axpy_f64(double *y, double alpha, const double *x, int n);

#endif
