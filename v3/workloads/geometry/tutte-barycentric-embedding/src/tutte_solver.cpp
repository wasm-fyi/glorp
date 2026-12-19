#include "tutte.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static void* alloc_zero(size_t bytes) {
  void* p = glorp_malloc(bytes);
  if (p) {
    uint8_t* b = static_cast<uint8_t*>(p);
    for (size_t i = 0; i < bytes; i++) b[i] = 0;
  }
  return p;
}

void pin_convex_boundary(const Mesh* m, Vec2* uv, double rx, double ry, double rot) {
  const int32_t bn = m->boundary_len;
  double total_len = 0.0;
  double* cum = static_cast<double*>(alloc_zero(sizeof(double) * (bn + 1)));
  cum[0] = 0.0;
  for (int32_t k = 0; k < bn; k++) {
    int32_t i0 = m->boundary_loop[k];
    int32_t i1 = m->boundary_loop[(k + 1) % bn];
    double dx = m->pos[i1].x - m->pos[i0].x;
    double dy = m->pos[i1].y - m->pos[i0].y;
    double dz = m->pos[i1].z - m->pos[i0].z;
    total_len += sqrt(dx * dx + dy * dy + dz * dz);
    cum[k + 1] = total_len;
  }
  for (int32_t k = 0; k < bn; k++) {
    int32_t vid = m->boundary_loop[k];
    double th = rot + 2.0 * M_PI * (cum[k] / total_len);
    uv[vid] = Vec2{rx * cos(th), ry * sin(th)};
  }
  glorp_free(cum);
}

static inline double dist3(const Vec3& a, const Vec3& b) {
  double dx = b.x - a.x;
  double dy = b.y - a.y;
  double dz = b.z - a.z;
  return sqrt(dx * dx + dy * dy + dz * dz);
}

// tan(angle / 2) for angle between unit vectors u and v: |(u x v)| / (1 + u.v)
static inline double half_tan_angle(const Vec3& o, const Vec3& a, const Vec3& b) {
  double ax = a.x - o.x, ay = a.y - o.y, az = a.z - o.z;
  double bx = b.x - o.x, by = b.y - o.y, bz = b.z - o.z;
  double la = sqrt(ax * ax + ay * ay + az * az);
  double lb = sqrt(bx * bx + by * by + bz * bz);
  if (__builtin_expect(la < 1.0e-12 || lb < 1.0e-12, 0)) return 0.0;
  ax /= la; ay /= la; az /= la;
  bx /= lb; by /= lb; bz /= lb;
  double dot = ax * bx + ay * by + az * bz;
  double cx = ay * bz - az * by;
  double cy = az * bx - ax * bz;
  double cz = ax * by - ay * bx;
  double cross_len = sqrt(cx * cx + cy * cy + cz * cz);
  double denom = 1.0 + dot;
  if (__builtin_expect(denom < 1.0e-12, 0)) return 1.0e6;
  return cross_len / denom;
}

SparseTutteSystem* assemble_tutte_system(const Mesh* m, const Vec2* uv, WeightScheme scheme) {
  const int32_t nv = m->num_verts;
  SparseTutteSystem* sys = static_cast<SparseTutteSystem*>(alloc_zero(sizeof(SparseTutteSystem)));
  sys->v_to_row = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nv));

  int32_t n_int = 0;
  for (int32_t i = 0; i < nv; i++) {
    if (m->is_boundary[i]) {
      sys->v_to_row[i] = -1;
    } else {
      sys->v_to_row[i] = n_int++;
    }
  }
  sys->n_interior = n_int;
  sys->row_to_v = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * n_int));
  sys->row_ptr = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * (n_int + 1)));
  sys->rhs_u = static_cast<double*>(alloc_zero(sizeof(double) * n_int));
  sys->rhs_v = static_cast<double*>(alloc_zero(sizeof(double) * n_int));

  int32_t nnz = 0;
  for (int32_t i = 0; i < nv; i++) {
    int32_t row = sys->v_to_row[i];
    if (row < 0) continue;
    sys->row_to_v[row] = i;
    sys->row_ptr[row] = nnz;
    for (int32_t p = m->ring_ptr[i]; p < m->ring_ptr[i + 1]; p++) {
      int32_t nb = m->ring_nbr[p];
      if (sys->v_to_row[nb] >= 0) nnz++;
    }
  }
  sys->row_ptr[n_int] = nnz;
  sys->col_row = static_cast<int32_t*>(alloc_zero(sizeof(int32_t) * nnz));
  sys->weights = static_cast<double*>(alloc_zero(sizeof(double) * nnz));

  double local_w[64];
  for (int32_t row = 0; row < n_int; row++) {
    int32_t v = sys->row_to_v[row];
    int32_t start = m->ring_ptr[v];
    int32_t end = m->ring_ptr[v + 1];
    int32_t k = end - start;
    double w_sum = 0.0;

    if (scheme == WeightScheme::Uniform) {
      double inv_k = 1.0 / static_cast<double>(k);
      for (int32_t j = 0; j < k; j++) {
        local_w[j] = inv_k;
      }
      w_sum = 1.0;
    } else {
      for (int32_t j = 0; j < k; j++) {
        int32_t nb_prev = m->ring_nbr[start + ((j + k - 1) % k)];
        int32_t nb_cur = m->ring_nbr[start + j];
        int32_t nb_next = m->ring_nbr[start + ((j + 1) % k)];
        double t1 = half_tan_angle(m->pos[v], m->pos[nb_prev], m->pos[nb_cur]);
        double t2 = half_tan_angle(m->pos[v], m->pos[nb_cur], m->pos[nb_next]);
        double d = dist3(m->pos[v], m->pos[nb_cur]);
        double w = (__builtin_expect(d > 1.0e-12, 1)) ? (t1 + t2) / d : 1.0;
        if (w < 1.0e-9) w = 1.0e-9;
        local_w[j] = w;
        w_sum += w;
      }
      double inv_sum = 1.0 / w_sum;
      for (int32_t j = 0; j < k; j++) {
        local_w[j] *= inv_sum;
      }
    }

    int32_t dst = sys->row_ptr[row];
    double bu = 0.0;
    double bv = 0.0;
    for (int32_t j = 0; j < k; j++) {
      int32_t nb = m->ring_nbr[start + j];
      int32_t nb_row = sys->v_to_row[nb];
      double wij = local_w[j];
      if (nb_row >= 0) {
        sys->col_row[dst] = nb_row;
        sys->weights[dst] = wij;
        dst++;
      } else {
        bu += wij * uv[nb].u;
        bv += wij * uv[nb].v;
      }
    }
    sys->rhs_u[row] = bu;
    sys->rhs_v[row] = bv;
  }

  return sys;
}

struct SolverCtx {
  const SparseTutteSystem* sys;
  double* x_uv; // interleaved [u0, v0, u1, v1, ...] of length 2*n_interior
  double tol2;
  int32_t max_iters;
  int32_t final_iter;
  double final_res2;
};

static void sor_relax_tail(SolverCtx* ctx, int32_t iter, double omega) {
  const SparseTutteSystem* sys = ctx->sys;
  const int32_t n = sys->n_interior;
  double* x = ctx->x_uv;
  double max_diff2 = 0.0;

  const v128_t v_omega = wasm_f64x2_splat(omega);
  const v128_t v_one_minus_omega = wasm_f64x2_splat(1.0 - omega);

  for (int32_t r = 0; r < n; r++) {
    v128_t sum = wasm_f64x2_make(sys->rhs_u[r], sys->rhs_v[r]);
    int32_t p0 = sys->row_ptr[r];
    int32_t p1 = sys->row_ptr[r + 1];
    for (int32_t p = p0; p < p1; p++) {
      int32_t col = sys->col_row[p];
      v128_t w = wasm_f64x2_splat(sys->weights[p]);
      v128_t nb_uv = wasm_v128_load(&x[col * 2]);
      sum = wasm_f64x2_relaxed_madd(w, nb_uv, sum);
    }

    v128_t old_uv = wasm_v128_load(&x[r * 2]);
    v128_t scaled_old = wasm_f64x2_mul(v_one_minus_omega, old_uv);
    v128_t new_uv = wasm_f64x2_relaxed_madd(v_omega, sum, scaled_old);
    wasm_v128_store(&x[r * 2], new_uv);

    v128_t diff = wasm_f64x2_sub(new_uv, old_uv);
    double du = wasm_f64x2_extract_lane(diff, 0);
    double dv = wasm_f64x2_extract_lane(diff, 1);
    double d2 = du * du + dv * dv;

    // Use relaxed laneselect on integer bitmask for branchless max-update tracking
    int32_t take_new = (d2 > max_diff2) ? -1 : 0;
    v128_t mask = wasm_i32x4_splat(take_new);
    v128_t cand = wasm_i32x4_relaxed_laneselect(
        wasm_f64x2_splat(d2), wasm_f64x2_splat(max_diff2), mask);
    max_diff2 = wasm_f64x2_extract_lane(cand, 0);
  }

  ctx->final_iter = iter + 1;
  ctx->final_res2 = max_diff2;

  if (__builtin_expect(max_diff2 <= ctx->tol2 || iter + 1 >= ctx->max_iters, 0)) {
    return;
  }
  __attribute__((musttail)) return sor_relax_tail(ctx, iter + 1, omega);
}

TutteResult solve_tutte_relaxed_simd(
    const Mesh* m,
    const SparseTutteSystem* sys,
    Vec2* uv,
    double tol,
    int32_t max_iters) {
  const int32_t n = sys->n_interior;
  double* x_uv = static_cast<double*>(alloc_zero(sizeof(double) * n * 2));
  for (int32_t r = 0; r < n; r++) {
    int32_t vid = sys->row_to_v[r];
    x_uv[r * 2 + 0] = uv[vid].u;
    x_uv[r * 2 + 1] = uv[vid].v;
  }

  SolverCtx ctx{sys, x_uv, tol * tol, max_iters, 0, 0.0};
  // Over-relaxation omega = 1.62 for rapid monotonic convergence on barycentric graph Laplacians
  sor_relax_tail(&ctx, 0, 1.62);

  for (int32_t r = 0; r < n; r++) {
    int32_t vid = sys->row_to_v[r];
    uv[vid] = Vec2{x_uv[r * 2 + 0], x_uv[r * 2 + 1]};
  }
  glorp_free(x_uv);

  int32_t flipped = 0;
  double energy = 0.0;
  for (int32_t t = 0; t < m->num_tris; t++) {
    const Tri& tri = m->tris[t];
    Vec2 a = uv[tri.a];
    Vec2 b = uv[tri.b];
    Vec2 c = uv[tri.c];
    double area2 = (b.u - a.u) * (c.v - a.v) - (b.v - a.v) * (c.u - a.u);
    if (__builtin_expect(area2 <= 1.0e-12, 0)) {
      flipped++;
    }
    double d_ab = (b.u - a.u) * (b.u - a.u) + (b.v - a.v) * (b.v - a.v);
    double d_bc = (c.u - b.u) * (c.u - b.u) + (c.v - b.v) * (c.v - b.v);
    double d_ca = (a.u - c.u) * (a.u - c.u) + (a.v - c.v) * (a.v - c.v);
    energy += d_ab + d_bc + d_ca;
  }

  return TutteResult{uv, ctx.final_iter, flipped, sqrt(ctx.final_res2), energy};
}
