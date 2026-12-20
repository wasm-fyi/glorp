module fft_poisson3d;

import math_util;

// 3D Periodic Spectral FFT Poisson Solver on a 16 x 16 x 16 cubic mesh (4096 voxels):
//   -nabla_h^2 phi(x, y, z) = rho(x, y, z)
// Uses 1D radix-2 Cooley-Tukey FFT with SIMD128 double[<2>] butterfly arithmetic
// swept across X, Y, Z dimensions, exact discrete 7-point Laplacian eigenvalues,
// and direct physical-space 3D finite-difference residual verification.

const int N = 16;
const int N3 = N * N * N; // 4096

struct Fft3DWorkspace {
    double[N3] rho;
    double[N3] re;
    double[N3] im;
    double[N] sin2_k;
    double[N / 2] tw_re;
    double[N / 2] tw_im;
    double[N] line_re;
    double[N] line_im;
}

Fft3DWorkspace g_fft;

fn void fft1d_16(double* re, double* im, double* tw_re, double* tw_im, bool inverse) {
    // Bit-reversal permutation for N = 16
    int[16] bitrev = { 0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15 };
    for (int i = 0; i < 16; i++) {
        int j = bitrev[i];
        if (i < j) {
            double tr = re[i]; re[i] = re[j]; re[j] = tr;
            double ti = im[i]; im[i] = im[j]; im[j] = ti;
        }
    }

    double sign = inverse ? 1.0 : -1.0;

    // Stage 1 (len = 2, twiddle = 1): scalar pairs
    for (int i = 0; i < 16; i += 2) {
        double ur = re[i];     double ui = im[i];
        double vr = re[i + 1]; double vi = im[i + 1];
        re[i]     = ur + vr;   im[i]     = ui + vi;
        re[i + 1] = ur - vr;   im[i + 1] = ui - vi;
    }

    // Stages 2..4 (len = 4, 8, 16) using SIMD128 double[<2>] vectorized butterflies
    for (int half = 2; half < 16; half <<= 1) {
        int len = half << 1;
        int tw_step = 8 / half;
        for (int start = 0; start < 16; start += len) {
            for (int k = 0; k < half; k += 2) {
                int t0 = k * tw_step;
                int t1 = (k + 1) * tw_step;
                double[<2>] wr = { tw_re[t0], tw_re[t1] };
                double[<2>] wi = { tw_im[t0] * sign, tw_im[t1] * sign };

                int iu = start + k;
                int iv = iu + half;

                double[<2>] ur = { re[iu], re[iu + 1] };
                double[<2>] ui = { im[iu], im[iu + 1] };
                double[<2>] xr = { re[iv], re[iv + 1] };
                double[<2>] xi = { im[iv], im[iv + 1] };

                double[<2>] vr = xr * wr - xi * wi;
                double[<2>] vi = xr * wi + xi * wr;

                double[<2>] out_ur = ur + vr;
                double[<2>] out_ui = ui + vi;
                double[<2>] out_vr = ur - vr;
                double[<2>] out_vi = ui - vi;

                re[iu] = out_ur[0]; re[iu + 1] = out_ur[1];
                im[iu] = out_ui[0]; im[iu + 1] = out_ui[1];
                re[iv] = out_vr[0]; re[iv + 1] = out_vr[1];
                im[iv] = out_vi[0]; im[iv + 1] = out_vi[1];
            }
        }
    }

    if (inverse) {
        double[<2>] inv_n = { 1.0 / 16.0, 1.0 / 16.0 };
        for (int i = 0; i < 16; i += 2) {
            double[<2>] vr = { re[i], re[i + 1] };
            double[<2>] vi = { im[i], im[i + 1] };
            vr *= inv_n;
            vi *= inv_n;
            re[i] = vr[0]; re[i + 1] = vr[1];
            im[i] = vi[0]; im[i + 1] = vi[1];
        }
    }
}

fn void fft3d(Fft3DWorkspace* w, bool inverse) {
    // 1. Transform along X (contiguous)
    for (int z = 0; z < N; z++) {
        for (int y = 0; y < N; y++) {
            int base = (z * N + y) * N;
            fft1d_16(&w.re[base], &w.im[base], &w.tw_re[0], &w.tw_im[0], inverse);
        }
    }
    // 2. Transform along Y (stride N)
    for (int z = 0; z < N; z++) {
        for (int x = 0; x < N; x++) {
            for (int y = 0; y < N; y++) {
                int idx = (z * N + y) * N + x;
                w.line_re[y] = w.re[idx];
                w.line_im[y] = w.im[idx];
            }
            fft1d_16(&w.line_re[0], &w.line_im[0], &w.tw_re[0], &w.tw_im[0], inverse);
            for (int y = 0; y < N; y++) {
                int idx = (z * N + y) * N + x;
                w.re[idx] = w.line_re[y];
                w.im[idx] = w.line_im[y];
            }
        }
    }
    // 3. Transform along Z (stride N*N)
    for (int y = 0; y < N; y++) {
        for (int x = 0; x < N; x++) {
            for (int z = 0; z < N; z++) {
                int idx = (z * N + y) * N + x;
                w.line_re[z] = w.re[idx];
                w.line_im[z] = w.im[idx];
            }
            fft1d_16(&w.line_re[0], &w.line_im[0], &w.tw_re[0], &w.tw_im[0], inverse);
            for (int z = 0; z < N; z++) {
                int idx = (z * N + y) * N + x;
                w.re[idx] = w.line_re[z];
                w.im[idx] = w.line_im[z];
            }
        }
    }
}

fn ulong run_fft_poisson3d() {
    Fft3DWorkspace* w = &g_fft;

    // Precompute twiddles and discrete 7-point Laplacian eigenvalues
    for (int k = 0; k < N / 2; k++) {
        double ang = math_util::TWO_PI * (double)k / (double)N;
        w.tw_re[k] = math_util::cos_d(ang);
        w.tw_im[k] = math_util::sin_d(ang);
    }
    double h_grid = 1.0 / (double)N;
    double inv_h2 = 1.0 / (h_grid * h_grid);
    for (int k = 0; k < N; k++) {
        double s = math_util::sin_d(math_util::PI * (double)k / (double)N);
        w.sin2_k[k] = 4.0 * inv_h2 * s * s;
    }

    // Synthesize zero-mean multi-mode charge density rho(x, y, z) on [0, 1)^3
    double mean_rho = 0.0;
    for (int z = 0; z < N; z++) {
        double fz = (double)z * h_grid;
        double sz1 = math_util::sin_d(math_util::TWO_PI * fz);
        double cz2 = math_util::cos_d(4.0 * math_util::PI * fz);
        for (int y = 0; y < N; y++) {
            double fy = (double)y * h_grid;
            double sy1 = math_util::sin_d(math_util::TWO_PI * fy);
            double cy3 = math_util::cos_d(6.0 * math_util::PI * fy);
            for (int x = 0; x < N; x++) {
                double fx = (double)x * h_grid;
                double sx1 = math_util::sin_d(math_util::TWO_PI * fx);
                double cx2 = math_util::cos_d(4.0 * math_util::PI * fx);
                double val = 2.5 * sx1 * sy1 * sz1
                           - 1.3 * cx2 * cy3 * cz2
                           + 0.8 * math_util::sin_d(4.0 * math_util::PI * (fx + fy)) * cz2;
                int idx = (z * N + y) * N + x;
                w.rho[idx] = val;
                mean_rho += val;
            }
        }
    }
    mean_rho /= (double)N3;
    for (int i = 0; i < N3; i++) {
        w.rho[i] -= mean_rho;
        w.re[i] = w.rho[i];
        w.im[i] = 0.0;
    }

    // Forward 3D FFT
    fft3d(w, false);

    // Spectral Poisson solve: phi_hat(k) = rho_hat(k) / lambda(k), DC mode = 0
    for (int kz = 0; kz < N; kz++) {
        double lz = w.sin2_k[kz];
        for (int ky = 0; ky < N; ky++) {
            double lyz = lz + w.sin2_k[ky];
            for (int kx = 0; kx < N; kx++) {
                int idx = (kz * N + ky) * N + kx;
                if (kx == 0 && ky == 0 && kz == 0) {
                    w.re[idx] = 0.0;
                    w.im[idx] = 0.0;
                } else {
                    double inv_lam = 1.0 / (lyz + w.sin2_k[kx]);
                    w.re[idx] *= inv_lam;
                    w.im[idx] *= inv_lam;
                }
            }
        }
    }

    // Inverse 3D FFT -> physical potential phi stored in w.re
    fft3d(w, true);

    // Direct 3D finite-difference verification: || -nabla_h^2 phi - rho ||_2 / || rho ||_2
    double err2 = 0.0;
    double rho2 = 0.0;
    double max_im = 0.0;
    for (int z = 0; z < N; z++) {
        int zm = (z + N - 1) & (N - 1);
        int zp = (z + 1) & (N - 1);
        for (int y = 0; y < N; y++) {
            int ym = (y + N - 1) & (N - 1);
            int yp = (y + 1) & (N - 1);
            for (int x = 0; x < N; x++) {
                int xm = (x + N - 1) & (N - 1);
                int xp = (x + 1) & (N - 1);
                int c = (z * N + y) * N + x;
                double phi_c = w.re[c];
                double neg_lap = inv_h2 * (
                    6.0 * phi_c
                    - w.re[(z * N + y) * N + xm] - w.re[(z * N + y) * N + xp]
                    - w.re[(z * N + ym) * N + x] - w.re[(z * N + yp) * N + x]
                    - w.re[(zm * N + y) * N + x] - w.re[(zp * N + y) * N + x]
                );
                double d = neg_lap - w.rho[c];
                err2 += d * d;
                rho2 += w.rho[c] * w.rho[c];
                double ai = math_util::fabs(w.im[c]);
                if (ai > max_im) max_im = ai;
            }
        }
    }

    double rel_err = math_util::sqrt_d(err2 / rho2);
    if (rel_err > 1.0e-10 || max_im > 1.0e-10) return 0xDEAD000300000001UL;

    // Hash physical potential field and electrostatic energy
    double energy = 0.0;
    ulong h = math_util::fnv1a_init();
    for (int i = 0; i < N3; i++) {
        energy += 0.5 * w.rho[i] * w.re[i] * h_grid * h_grid * h_grid;
        if ((i & 15) == 0) {
            h = math_util::fnv1a_quant(h, w.re[i], 1.0e9);
        }
    }
    h = math_util::fnv1a_quant(h, energy, 1.0e11);
    return h;
}
