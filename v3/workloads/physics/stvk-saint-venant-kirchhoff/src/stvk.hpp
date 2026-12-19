#pragma once

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include "glorp_shim.h"

struct Vec3 {
    double x, y, z;

    Vec3 operator+(const Vec3& o) const { return {x + o.x, y + o.y, z + o.z}; }
    Vec3 operator-(const Vec3& o) const { return {x - o.x, y - o.y, z - o.z}; }
    Vec3 operator*(double s) const { return {x * s, y * s, z * s}; }
    double dot(const Vec3& o) const { return x * o.x + y * o.y + z * o.z; }
    Vec3 cross(const Vec3& o) const {
        return {y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x};
    }
    double norm_sq() const { return x * x + y * y + z * z; }
    double norm() const { return sqrt(norm_sq()); }
};

struct Mat3 {
    double m[3][3];

    static Mat3 identity() {
        return {{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}};
    }
    static Mat3 zero() {
        return {{{0, 0, 0}, {0, 0, 0}, {0, 0, 0}}};
    }
    Mat3 transpose() const {
        Mat3 r{};
        for (int i = 0; i < 3; i++)
            for (int j = 0; j < 3; j++)
                r.m[i][j] = m[j][i];
        return r;
    }
    Mat3 operator+(const Mat3& o) const {
        Mat3 r{};
        for (int i = 0; i < 3; i++)
            for (int j = 0; j < 3; j++)
                r.m[i][j] = m[i][j] + o.m[i][j];
        return r;
    }
    Mat3 operator-(const Mat3& o) const {
        Mat3 r{};
        for (int i = 0; i < 3; i++)
            for (int j = 0; j < 3; j++)
                r.m[i][j] = m[i][j] - o.m[i][j];
        return r;
    }
    Mat3 operator*(double s) const {
        Mat3 r{};
        for (int i = 0; i < 3; i++)
            for (int j = 0; j < 3; j++)
                r.m[i][j] = m[i][j] * s;
        return r;
    }
    Mat3 mul(const Mat3& o) const {
        Mat3 r = zero();
        for (int i = 0; i < 3; i++)
            for (int k = 0; k < 3; k++)
                for (int j = 0; j < 3; j++)
                    r.m[i][j] += m[i][k] * o.m[k][j];
        return r;
    }
    Vec3 mul_vec(const Vec3& v) const {
        return {
            m[0][0] * v.x + m[0][1] * v.y + m[0][2] * v.z,
            m[1][0] * v.x + m[1][1] * v.y + m[1][2] * v.z,
            m[2][0] * v.x + m[2][1] * v.y + m[2][2] * v.z
        };
    }
    double trace() const { return m[0][0] + m[1][1] + m[2][2]; }
    double det() const {
        return m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) -
               m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]) +
               m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0]);
    }
    Mat3 inverse() const {
        double d = det();
        double inv = (fabs(d) > 1e-18) ? (1.0 / d) : 0.0;
        Mat3 r{};
        r.m[0][0] = (m[1][1] * m[2][2] - m[1][2] * m[2][1]) * inv;
        r.m[0][1] = (m[0][2] * m[2][1] - m[0][1] * m[2][2]) * inv;
        r.m[0][2] = (m[0][1] * m[1][2] - m[0][2] * m[1][1]) * inv;
        r.m[1][0] = (m[1][2] * m[2][0] - m[1][0] * m[2][2]) * inv;
        r.m[1][1] = (m[0][0] * m[2][2] - m[0][2] * m[2][0]) * inv;
        r.m[1][2] = (m[0][2] * m[1][0] - m[0][0] * m[1][2]) * inv;
        r.m[2][0] = (m[1][0] * m[2][1] - m[1][1] * m[2][0]) * inv;
        r.m[2][1] = (m[0][1] * m[2][0] - m[0][0] * m[2][1]) * inv;
        r.m[2][2] = (m[0][0] * m[1][1] - m[0][1] * m[1][0]) * inv;
        return r;
    }
};

struct TetElement {
    int n[4];
    Mat3 dm_inv;
    double rest_vol;
    Vec3 fiber_dir; // local composite fiber reinforcement axis
};

struct StvkMaterial {
    double lambda;
    double mu;
    double fiber_k; // anisotropic composite membrane fiber stiffness
};

struct ShellMesh {
    int num_nodes;
    int num_tets;
    Vec3* rest_pos;
    Vec3* pos;
    Vec3* ext_force;
    uint8_t* fixed;
    TetElement* tets;
    int* csr_row_ptr;
    int* csr_col_idx;
    int csr_nnz;
    int* diag_blk_idx;
    uint64_t surf_vcache_hash;
};

struct StvkMetrics {
    double strain_energy;
    double max_green_strain;
    double avg_disp;
    double final_residual;
    int newton_iters;
    int cg_iters;
    uint64_t state_hash;
};

ShellMesh* build_cylindrical_shell(int nu, int nv);
ShellMesh* build_hypar_membrane(int nu, int nv);
StvkMetrics solve_stvk_nonlinear(ShellMesh* mesh, const StvkMaterial& mat, int load_steps);

extern "C" {
void stvk_mm_reset(void);
void stvk_mm_upload_csr(int32_t num_rows, int32_t nnz, const int32_t* row_ptr, const int32_t* col_idx, const double* vals);
void stvk_mm_zero_blocks(int32_t nnz);
void stvk_mm_add_block(int32_t blk_idx, const double* k3x3);
void stvk_mm_read_block(int32_t blk_idx, double* dst3x3);
void stvk_mm_spmv(const double* x, double* y, const uint8_t* fixed);
uint64_t stvk_mm_spmv_calls(void);
}
