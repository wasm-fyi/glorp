#pragma once

#include <stdint.h>
#include <stddef.h>

enum class WeightScheme : uint8_t {
  Uniform = 0,
  MeanValue = 1,
};

struct Vec3 {
  double x;
  double y;
  double z;
};

struct Vec2 {
  double u;
  double v;
};

struct Tri {
  int32_t a;
  int32_t b;
  int32_t c;
};

struct Mesh {
  int32_t num_verts;
  int32_t num_tris;
  Vec3* pos;
  Tri* tris;
  // Ordered 1-ring CSR for vertices (CCW around interior vertices)
  int32_t* ring_ptr;
  int32_t* ring_nbr;
  uint8_t* is_boundary;
  int32_t* boundary_loop;
  int32_t boundary_len;
};

struct SparseTutteSystem {
  int32_t n_interior;
  int32_t* v_to_row;   // -1 for boundary vertices, 0..n_interior-1 for interior
  int32_t* row_to_v;
  int32_t* row_ptr;
  int32_t* col_row;    // interior row index
  double* weights;     // w_ij (row sums <= 1.0)
  double* rhs_u;       // sum_{b in boundary} w_ib * u_b
  double* rhs_v;       // sum_{b in boundary} w_ib * v_b
};

struct TutteResult {
  Vec2* uv;
  int32_t iterations;
  int32_t flipped_tris;
  double residual;
  double dirichlet_energy;
};

Mesh* build_bumped_grid_mesh(int32_t nx, int32_t ny);
Mesh* build_polar_disk_mesh(int32_t rings, int32_t sectors);
bool extract_ordered_rings_and_boundary(Mesh* m);

void pin_convex_boundary(const Mesh* m, Vec2* uv, double rx, double ry, double rot);
SparseTutteSystem* assemble_tutte_system(const Mesh* m, const Vec2* uv, WeightScheme scheme);
TutteResult solve_tutte_relaxed_simd(
    const Mesh* m,
    const SparseTutteSystem* sys,
    Vec2* uv,
    double tol,
    int32_t max_iters);
