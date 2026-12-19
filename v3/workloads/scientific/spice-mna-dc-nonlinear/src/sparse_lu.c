#include "spice.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

#define XXH_INLINE_ALL
#include "xxhash.h"

void csr_init(CsrMna *m, int dim) {
    m->dim = dim;
    m->nnz = 0;
    for (int i = 0; i <= dim; i++) {
        m->row_ptr[i] = 0;
    }
    for (int i = 0; i < dim; i++) {
        m->rhs[i] = 0.0;
    }
}

void csr_add_entry(CsrMna *m, int r, int c, double v) {
    if (r < 0 || c < 0 || r >= m->dim || c >= m->dim || v == 0.0) {
        return;
    }
    int start = m->row_ptr[r];
    int end = m->row_ptr[r + 1];
    for (int idx = start; idx < end; idx++) {
        if (m->col_idx[idx] == c) {
            m->vals[idx] += v;
            return;
        }
    }
    if (m->nnz >= MAX_CSR_NNZ) {
        return;
    }
    /* Insert keeping column order within row r by shifting tail */
    int ins = end;
    while (ins > start && m->col_idx[ins - 1] > c) {
        ins--;
    }
    for (int idx = m->nnz; idx > ins; idx--) {
        m->col_idx[idx] = m->col_idx[idx - 1];
        m->vals[idx] = m->vals[idx - 1];
    }
    m->col_idx[ins] = c;
    m->vals[ins] = v;
    m->nnz++;
    for (int row = r + 1; row <= m->dim; row++) {
        m->row_ptr[row]++;
    }
}

void csr_add_rhs(CsrMna *m, int r, double v) {
    if (r >= 0 && r < m->dim) {
        m->rhs[r] += v;
    }
}

void csr_stamp_conductance(CsrMna *m, int n0, int n1, double g) {
    int i0 = n0 - 1;
    int i1 = n1 - 1;
    if (n0 > 0) csr_add_entry(m, i0, i0, g);
    if (n1 > 0) csr_add_entry(m, i1, i1, g);
    if (n0 > 0 && n1 > 0) {
        csr_add_entry(m, i0, i1, -g);
        csr_add_entry(m, i1, i0, -g);
    }
}

void csr_stamp_vccs(CsrMna *m, int out_p, int out_n, int ctrl_p, int ctrl_n, double gm) {
    int op = out_p - 1;
    int on = out_n - 1;
    int cp = ctrl_p - 1;
    int cn = ctrl_n - 1;
    if (out_p > 0 && ctrl_p > 0) csr_add_entry(m, op, cp, gm);
    if (out_p > 0 && ctrl_n > 0) csr_add_entry(m, op, cn, -gm);
    if (out_n > 0 && ctrl_p > 0) csr_add_entry(m, on, cp, -gm);
    if (out_n > 0 && ctrl_n > 0) csr_add_entry(m, on, cn, gm);
}

void csr_stamp_vsrc(CsrMna *m, int np, int nn, int branch_var, double val) {
    if (np > 0) {
        csr_add_entry(m, np - 1, branch_var, 1.0);
        csr_add_entry(m, branch_var, np - 1, 1.0);
    }
    if (nn > 0) {
        csr_add_entry(m, nn - 1, branch_var, -1.0);
        csr_add_entry(m, branch_var, nn - 1, -1.0);
    }
    csr_add_rhs(m, branch_var, val);
}

static double csr_max_residual_tail(const CsrMna *m, const double *x, int row, double max_res) {
    if (row >= m->dim) {
        return max_res;
    }
    double ax = 0.0;
    for (int idx = m->row_ptr[row]; idx < m->row_ptr[row + 1]; idx++) {
        ax += m->vals[idx] * x[m->col_idx[idx]];
    }
    double res = fabs(ax - m->rhs[row]);
    if (res > max_res) {
        max_res = res;
    }
    __attribute__((musttail))
    return csr_max_residual_tail(m, x, row + 1, max_res);
}

static MnaDenseSolve g_ws;

int csr_solve_lu(const CsrMna *m, double *x_out, double *residual_out) {
    int n = m->dim;
    g_ws.dim = n;
    memset(g_ws.a, 0, (size_t)(n * n) * sizeof(double));
    for (int r = 0; r < n; r++) {
        g_ws.b[r] = m->rhs[r];
        for (int idx = m->row_ptr[r]; idx < m->row_ptr[r + 1]; idx++) {
            g_ws.a[r * n + m->col_idx[idx]] += m->vals[idx];
        }
    }

    for (int col = 0; col < n; col++) {
        int piv = col;
        double best = fabs(g_ws.a[col * n + col]);
        for (int r = col + 1; r < n; r++) {
            double v = fabs(g_ws.a[r * n + col]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1e-18) {
            return 0;
        }
        if (piv != col) {
            for (int c = col; c < n; c++) {
                double tmp = g_ws.a[col * n + c];
                g_ws.a[col * n + c] = g_ws.a[piv * n + c];
                g_ws.a[piv * n + c] = tmp;
            }
            double tb = g_ws.b[col];
            g_ws.b[col] = g_ws.b[piv];
            g_ws.b[piv] = tb;
        }
        double diag = g_ws.a[col * n + col];
        for (int r = col + 1; r < n; r++) {
            double fac = g_ws.a[r * n + col] / diag;
            if (fac == 0.0) continue;
            g_ws.a[r * n + col] = 0.0;
            for (int c = col + 1; c < n; c++) {
                g_ws.a[r * n + c] -= fac * g_ws.a[col * n + c];
            }
            g_ws.b[r] -= fac * g_ws.b[col];
        }
    }

    for (int i = n - 1; i >= 0; i--) {
        double s = g_ws.b[i];
        for (int c = i + 1; c < n; c++) {
            s -= g_ws.a[i * n + c] * g_ws.x[c];
        }
        g_ws.x[i] = s / g_ws.a[i * n + i];
    }

    for (int i = 0; i < n; i++) {
        x_out[i] = g_ws.x[i];
    }
    if (residual_out) {
        *residual_out = csr_max_residual_tail(m, x_out, 0, 0.0);
    }
    return 1;
}

uint64_t spice_relaxed_hash(const uint8_t *buf, int len, uint64_t seed) {
    const v128_t perm = wasm_i8x16_const(3, 14, 1, 9, 12, 6, 0, 15, 7, 10, 4, 13, 2, 8, 11, 5);
    const v128_t wt = wasm_i8x16_const(17, 31, 47, 73, 19, 37, 59, 89, 23, 41, 67, 101, 29, 53, 83, 113);
    const v128_t mask = wasm_i32x4_const(-1, 0, -1, 0);
    v128_t acc = wasm_i32x4_const(0x243F6A88, (int32_t)0x85A308D3u, 0x13198A2E, 0x03707344);

    for (int i = 0; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t sw = wasm_i8x16_relaxed_swizzle(v, perm);
        v128_t dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sw, wt, acc);
        acc = wasm_i32x4_relaxed_laneselect(dot, wasm_i32x4_add(acc, sw), mask);
    }

    uint64_t l0 = (uint32_t)wasm_i32x4_extract_lane(acc, 0);
    uint64_t l1 = (uint32_t)wasm_i32x4_extract_lane(acc, 1);
    uint64_t l2 = (uint32_t)wasm_i32x4_extract_lane(acc, 2);
    uint64_t l3 = (uint32_t)wasm_i32x4_extract_lane(acc, 3);
    uint64_t xxh = XXH64(buf, (size_t)len, seed);
    return xxh ^ (l0 | (l1 << 32)) ^ ((l2 << 11) | (l3 >> 21));
}
