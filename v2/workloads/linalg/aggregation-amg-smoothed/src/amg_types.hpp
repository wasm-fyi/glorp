#ifndef AMG_TYPES_HPP
#define AMG_TYPES_HPP

#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"

namespace glorp_amg {

template <typename T>
struct Buf {
    T *ptr = nullptr;
    size_t len = 0;

    Buf() = default;
    explicit Buf(size_t n) { alloc(n); }
    ~Buf() { reset(); }

    Buf(const Buf &) = delete;
    Buf &operator=(const Buf &) = delete;

    Buf(Buf &&other) noexcept : ptr(other.ptr), len(other.len) {
        other.ptr = nullptr;
        other.len = 0;
    }
    Buf &operator=(Buf &&other) noexcept {
        if (this != &other) {
            reset();
            ptr = other.ptr;
            len = other.len;
            other.ptr = nullptr;
            other.len = 0;
        }
        return *this;
    }

    void reset() {
        if (ptr) {
            glorp_free(ptr);
            ptr = nullptr;
        }
        len = 0;
    }

    void alloc(size_t n) {
        reset();
        if (n > 0) {
            ptr = static_cast<T *>(glorp_calloc(n, sizeof(T)));
            len = n;
        }
    }

    void alloc_uninit(size_t n) {
        reset();
        if (n > 0) {
            ptr = static_cast<T *>(glorp_malloc(n * sizeof(T)));
            len = n;
        }
    }

    void zero() {
        if (ptr && len > 0) {
            memset(ptr, 0, len * sizeof(T));
        }
    }

    T &operator[](size_t i) { return ptr[i]; }
    const T &operator[](size_t i) const { return ptr[i]; }
    T *data() { return ptr; }
    const T *data() const { return ptr; }
    size_t size() const { return len; }
};

struct CsrMatrix {
    int32_t n_rows = 0;
    int32_t n_cols = 0;
    int32_t nnz = 0;
    Buf<int32_t> row_ptr;
    Buf<int32_t> col_idx;
    Buf<double> val;
    Buf<double> diag; // Diagonal values (for square matrices)

    void extract_diag();
};

struct AmgLevel {
    CsrMatrix A;
    CsrMatrix P;
    CsrMatrix R;
    Buf<double> work_x;
    Buf<double> work_b;
    Buf<double> work_r;
    double smoother_omega = 0.67;
    int32_t n_aggs = 0;
};

constexpr int32_t MAX_AMG_LEVELS = 6;

struct AmgHierarchy {
    AmgLevel levels[MAX_AMG_LEVELS];
    int32_t num_levels = 0;
    Buf<double> coarse_chol; // Dense lower-triangular Cholesky factor of coarsest A
    int32_t coarse_n = 0;
    bool coarse_ok = false;
};

struct SolveReport {
    int32_t iterations = 0;
    double init_res = 0.0;
    double final_res = 0.0;
    double rel_res = 0.0;
    double energy_norm = 0.0;
    uint64_t total_nnz = 0;
};

// Problem assembly (Q1 bilinear FEM on [0,1]^2 with rotated anisotropic tensor)
void assemble_anisotropic_q1_fem(CsrMatrix &A, Buf<double> &rhs, int32_t nx, int32_t ny,
                                 double eps, double angle_rad, double reaction);

// AMG setup pipeline
void build_amg_hierarchy(AmgHierarchy &H, CsrMatrix &&fine_A, double theta_soc, int32_t max_coarse_n);

// SIMD128 linear algebra & AMG-PCG solver kernels
double vec_dot_simd(const double *a, const double *b, int32_t n);
void vec_axpy_simd(double *y, double alpha, const double *x, int32_t n);
void vec_xpay_simd(double *y, double beta, const double *x, int32_t n);
void csr_matvec_simd(const CsrMatrix &A, const double *x, double *y);
SolveReport solve_amg_pcg(AmgHierarchy &H, const double *b, double *x, int32_t max_iters, double tol);

} // namespace glorp_amg

#endif // AMG_TYPES_HPP
