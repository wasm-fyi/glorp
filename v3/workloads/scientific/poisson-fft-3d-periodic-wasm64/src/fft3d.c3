module fft3d;

import math_det;

const int N = 32;
const int NH = N / 2;         // 16
const int NX_SPEC = NH + 1;   // 17 Hermitian-unique kx modes

struct Complex {
    double re;
    double im;
}

// Precomputed twiddle tables for radix-2 length N=32 and length NH=16 real-to-complex unpack
double[N] cos_n;
double[N] sin_n;
double[NH] cos_r2c;
double[NH] sin_r2c;

// 3D Real grid and R2C Hermitian frequency workspace: N x N x (N/2 + 1) complex modes
double[N * N * N] g_real_grid;
Complex[N * N * NX_SPEC] g_spec_grid;

// Pencil scratch buffers
Complex[N] g_pencil_c;
Complex[NH] g_pencil_half;

fn void init_twiddles() {
    for (int i = 0; i < N; i++) {
        double ang = -math_det::TWO_PI * (double)i / (double)N;
        cos_n[i] = math_det::cos(ang);
        sin_n[i] = math_det::sin(ang);
    }
    for (int k = 0; k < NH; k++) {
        double ang = -math_det::TWO_PI * (double)k / (double)N;
        cos_r2c[k] = math_det::cos(ang);
        sin_r2c[k] = math_det::sin(ang);
    }
}

// In-place Cooley-Tukey radix-2 complex FFT of length len (must be 16 or 32)
fn void fft1d_complex(Complex* buf, int len, bool inverse) {
    // Bit-reversal permutation
    int j = 0;
    for (int i = 1; i < len; i++) {
        int bit = len >> 1;
        while ((j & bit) != 0) {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if (i < j) {
            Complex tmp = buf[i];
            buf[i] = buf[j];
            buf[j] = tmp;
        }
    }

    int step_table = N / len;
    double inv_sign = inverse ? -1.0 : 1.0;

    for (int half = 1; half < len; half <<= 1) {
        int stride = half << 1;
        int tw_step = (N / stride);
        for (int start = 0; start < len; start += stride) {
            for (int k = 0; k < half; k++) {
                int tw_idx = k * tw_step;
                double wr = cos_n[tw_idx];
                double wi = inv_sign * sin_n[tw_idx];

                Complex a = buf[start + k];
                Complex b = buf[start + k + half];
                double tr = wr * b.re - wi * b.im;
                double ti = wr * b.im + wi * b.re;
                buf[start + k] = { a.re + tr, a.im + ti };
                buf[start + k + half] = { a.re - tr, a.im - ti };
            }
        }
    }

    if (inverse) {
        double inv_len = 1.0 / (double)len;
        for (int i = 0; i < len; i++) {
            buf[i].re *= inv_len;
            buf[i].im *= inv_len;
        }
    }
}

// Forward 1D real-to-complex FFT of length N=32 via packed length NH=16 complex FFT
fn void r2c_1d(double* r_in, Complex* c_out) {
    for (int i = 0; i < NH; i++) {
        g_pencil_half[i] = { r_in[2 * i], r_in[2 * i + 1] };
    }
    fft1d_complex(&g_pencil_half[0], NH, false);

    // k = 0 and k = N/2 (Nyquist)
    double z0r = g_pencil_half[0].re;
    double z0i = g_pencil_half[0].im;
    c_out[0] = { z0r + z0i, 0.0 };
    c_out[NH] = { z0r - z0i, 0.0 };

    // Unpack k = 1 .. NH-1 using even/odd twiddle recombination
    for (int k = 1; k < NH; k++) {
        Complex zk = g_pencil_half[k];
        Complex znk = g_pencil_half[NH - k];
        double er = 0.5 * (zk.re + znk.re);
        double ei = 0.5 * (zk.im - znk.im);
        double or_ = 0.5 * (zk.im + znk.im);
        double oi = -0.5 * (zk.re - znk.re);

        double wr = cos_r2c[k];
        double wi = sin_r2c[k];
        double tr = wr * or_ - wi * oi;
        double ti = wr * oi + wi * or_;
        c_out[k] = { er + tr, ei + ti };
    }
}

// Inverse 1D complex-to-real FFT from NX_SPEC=17 Hermitian modes to N=32 real values
fn void c2r_1d(Complex* c_in, double* r_out) {
    double a0 = c_in[0].re;
    double aN = c_in[NH].re;
    g_pencil_half[0] = { 0.5 * (a0 + aN), 0.5 * (a0 - aN) };

    for (int k = 1; k < NH; k++) {
        Complex xk = c_in[k];
        Complex xnk = c_in[NH - k];
        double er = 0.5 * (xk.re + xnk.re);
        double ei = 0.5 * (xk.im - xnk.im);
        double dr = 0.5 * (xk.re - xnk.re);
        double di = 0.5 * (xk.im + xnk.im);

        // Multiply (dr + i*di) by -i * exp(+i*2*pi*k/N) = (sin_r2c - i*cos_r2c) * ...
        // Forward used W = cos - i*sin (since sin_r2c has negative angle);
        // Inverse uses conj(W) / i = (-sin_r2c - i*cos_r2c)? Let's derive cleanly:
        // Forward: X_o_twiddled = W * O => O = conj(W) * (dr + i*di)
        // Here X_even = E, X_odd_tw = W * O = (dr + i*di)
        // Note g_pencil_half[k] = E + i * O
        // So O = conj(W) * (dr + i*di), where W = (cos_r2c, sin_r2c)
        double wr = cos_r2c[k];
        double wi = -sin_r2c[k]; // conj(W)
        double or_ = wr * dr - wi * di;
        double oi = wr * di + wi * dr;

        // Z[k] = E + i * O = (er - oi) + i*(ei + or_)
        g_pencil_half[k] = { er - oi, ei + or_ };
    }

    fft1d_complex(&g_pencil_half[0], NH, true);
    for (int i = 0; i < NH; i++) {
        r_out[2 * i] = g_pencil_half[i].re;
        r_out[2 * i + 1] = g_pencil_half[i].im;
    }
}

// Forward 3D Real-to-Complex FFT: g_real_grid -> g_spec_grid
fn void r2c_3d() {
    // 1. X-pencils (real -> Hermitian complex)
    for (int z = 0; z < N; z++) {
        for (int y = 0; y < N; y++) {
            int r_off = (z * N + y) * N;
            int s_off = (z * N + y) * NX_SPEC;
            r2c_1d(&g_real_grid[r_off], &g_spec_grid[s_off]);
        }
    }
    // 2. Y-pencils (complex)
    for (int z = 0; z < N; z++) {
        for (int kx = 0; kx < NX_SPEC; kx++) {
            for (int y = 0; y < N; y++) {
                g_pencil_c[y] = g_spec_grid[(z * N + y) * NX_SPEC + kx];
            }
            fft1d_complex(&g_pencil_c[0], N, false);
            for (int y = 0; y < N; y++) {
                g_spec_grid[(z * N + y) * NX_SPEC + kx] = g_pencil_c[y];
            }
        }
    }
    // 3. Z-pencils (complex)
    for (int y = 0; y < N; y++) {
        for (int kx = 0; kx < NX_SPEC; kx++) {
            for (int z = 0; z < N; z++) {
                g_pencil_c[z] = g_spec_grid[(z * N + y) * NX_SPEC + kx];
            }
            fft1d_complex(&g_pencil_c[0], N, false);
            for (int z = 0; z < N; z++) {
                g_spec_grid[(z * N + y) * NX_SPEC + kx] = g_pencil_c[z];
            }
        }
    }
}

// Inverse 3D Complex-to-Real FFT: g_spec_grid -> g_real_grid
fn void c2r_3d() {
    // 1. Z-pencils (inverse complex)
    for (int y = 0; y < N; y++) {
        for (int kx = 0; kx < NX_SPEC; kx++) {
            for (int z = 0; z < N; z++) {
                g_pencil_c[z] = g_spec_grid[(z * N + y) * NX_SPEC + kx];
            }
            fft1d_complex(&g_pencil_c[0], N, true);
            for (int z = 0; z < N; z++) {
                g_spec_grid[(z * N + y) * NX_SPEC + kx] = g_pencil_c[z];
            }
        }
    }
    // 2. Y-pencils (inverse complex)
    for (int z = 0; z < N; z++) {
        for (int kx = 0; kx < NX_SPEC; kx++) {
            for (int y = 0; y < N; y++) {
                g_pencil_c[y] = g_spec_grid[(z * N + y) * NX_SPEC + kx];
            }
            fft1d_complex(&g_pencil_c[0], N, true);
            for (int y = 0; y < N; y++) {
                g_spec_grid[(z * N + y) * NX_SPEC + kx] = g_pencil_c[y];
            }
        }
    }
    // 3. X-pencils (Hermitian complex -> real)
    for (int z = 0; z < N; z++) {
        for (int y = 0; y < N; y++) {
            int s_off = (z * N + y) * NX_SPEC;
            int r_off = (z * N + y) * N;
            c2r_1d(&g_spec_grid[s_off], &g_real_grid[r_off]);
        }
    }
}
