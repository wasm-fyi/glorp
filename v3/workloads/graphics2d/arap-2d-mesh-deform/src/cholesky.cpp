#include "arap.hpp"
#include <cmath>
#include <wasm_simd128.h>

namespace {

// Relaxed-SIMD 2-lane f64 dot product: sum_{k=0}^{len-1} a[k] * b[k]
inline double dot_f64_relaxed(const double *a, const double *b, size_t len) {
    v128_t acc = wasm_f64x2_splat(0.0);
    size_t k = 0;
    for (; k + 1 < len; k += 2) {
        v128_t va = wasm_v128_load(a + k);
        v128_t vb = wasm_v128_load(b + k);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (k < len) {
        sum += a[k] * b[k];
    }
    return sum;
}

// Tail-recursive forward substitution: L * y = b (solves both x and y channels simultaneously)
__attribute__((noinline))
void forward_step(const double *L, size_t n, size_t row,
                  const double *bx, const double *by,
                  double *yx, double *yy) {
    if (row >= n) return;
    const double *lrow = L + row * n;
    double sx = bx[row] - dot_f64_relaxed(lrow, yx, row);
    double sy = by[row] - dot_f64_relaxed(lrow, yy, row);
    double inv_diag = 1.0 / lrow[row];
    yx[row] = sx * inv_diag;
    yy[row] = sy * inv_diag;
    __attribute__((musttail)) return forward_step(L, n, row + 1, bx, by, yx, yy);
}

// Tail-recursive backward substitution: L^T * x = y
__attribute__((noinline))
void backward_step(const double *L, size_t n, size_t row_plus_1,
                   double *ox, double *oy) {
    if (row_plus_1 == 0) return;
    size_t row = row_plus_1 - 1;
    double sx = ox[row];
    double sy = oy[row];
    for (size_t j = row + 1; j < n; ++j) {
        double lji = L[j * n + row];
        sx -= lji * ox[j];
        sy -= lji * oy[j];
    }
    double inv_diag = 1.0 / L[row * n + row];
    ox[row] = sx * inv_diag;
    oy[row] = sy * inv_diag;
    __attribute__((musttail)) return backward_step(L, n, row, ox, oy);
}

} // namespace

bool cholesky_factor(SpriteMesh &mesh) {
    const size_t n = mesh.rest.size();
    mesh.chol_l.clear();
    for (size_t i = 0; i < n * n; ++i) mesh.chol_l.push_back(0.0);

    double *A = &mesh.chol_l[0];
    // Assemble cotangent Laplacian A = D - W
    for (size_t i = 0; i < n; ++i) {
        A[i * n + i] = mesh.diag_weight[i] + 1e-8;
        uint32_t beg = mesh.row_ptr[i];
        uint32_t end = mesh.row_ptr[i + 1];
        for (uint32_t e = beg; e < end; ++e) {
            uint32_t j = mesh.adj[e].to;
            A[i * n + j] -= mesh.adj[e].weight;
        }
    }

    // Add soft/stiff handle constraints
    for (size_t h = 0; h < mesh.handles.size(); ++h) {
        uint32_t vid = mesh.handles[h].vid;
        A[vid * n + vid] += mesh.handles[h].weight;
    }

    // In-place lower-triangular Cholesky: A = L * L^T
    for (size_t i = 0; i < n; ++i) {
        double *li = A + i * n;
        for (size_t j = 0; j < i; ++j) {
            double *lj = A + j * n;
            double sum = dot_f64_relaxed(li, lj, j);
            li[j] = (li[j] - sum) / lj[j];
        }
        double diag_sum = dot_f64_relaxed(li, li, i);
        double d = li[i] - diag_sum;
        if (d <= 1e-12) return false;
        li[i] = std::sqrt(d);
        for (size_t j = i + 1; j < n; ++j) {
            li[j] = 0.0;
        }
    }
    return true;
}

void cholesky_solve(const SpriteMesh &mesh, const double *bx, const double *by, double *ox, double *oy) {
    const size_t n = mesh.rest.size();
    const double *L = &mesh.chol_l[0];
    forward_step(L, n, 0, bx, by, ox, oy);
    backward_step(L, n, n, ox, oy);
}
