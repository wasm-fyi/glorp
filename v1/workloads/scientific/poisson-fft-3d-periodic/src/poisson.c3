module poisson;

import fft3d;
import math_det;

enum GreenKernel {
    SEVEN_POINT,
    MEHRSTELLEN_4TH,
    SPECTRAL_EXACT,
}

double[fft3d::N * fft3d::N * fft3d::N] g_rho;
double[fft3d::N * fft3d::N * fft3d::N] g_phi;

// Solves nabla^2 phi = -rho on periodic domain [0, L)^3 using 3D R2C FFT
// and the selected spectral/discrete Green's function.
fn void solve_periodic(double box_len, GreenKernel kernel) {
    int n = fft3d::N;
    double h = box_len / (double)n;
    double h2 = h * h;

    // Copy charge density into FFT real workspace and enforce zero net charge
    double sum_rho = 0.0;
    int total = n * n * n;
    for (int i = 0; i < total; i++) {
        sum_rho += g_rho[i];
    }
    double mean_rho = sum_rho / (double)total;
    for (int i = 0; i < total; i++) {
        fft3d::g_real_grid[i] = g_rho[i] - mean_rho;
    }

    fft3d::r2c_3d();

    // Precompute cos(2*pi*k/N) and integer wavenumber k_signed
    double[fft3d::N] ck;
    double[fft3d::N] ks;
    double dk = math_det::TWO_PI / box_len;
    for (int k = 0; k < n; k++) {
        ck[k] = math_det::cos(math_det::TWO_PI * (double)k / (double)n);
        int sk = (k <= fft3d::NH) ? k : (k - n);
        ks[k] = (double)sk * dk;
    }

    for (int kz = 0; kz < n; kz++) {
        double cz = ck[kz];
        double kzw = ks[kz];
        for (int ky = 0; ky < n; ky++) {
            double cy = ck[ky];
            double kyw = ks[ky];
            int row_off = (kz * n + ky) * fft3d::NX_SPEC;
            for (int kx = 0; kx < fft3d::NX_SPEC; kx++) {
                if (kx == 0 && ky == 0 && kz == 0) {
                    fft3d::g_spec_grid[row_off] = { 0.0, 0.0 };
                    continue;
                }
                double cx = ck[kx];
                double green = 0.0;

                switch (kernel) {
                case GreenKernel.SEVEN_POINT:
                    double denom7 = 2.0 * (3.0 - cx - cy - cz) / h2;
                    green = 1.0 / denom7;
                case GreenKernel.MEHRSTELLEN_4TH:
                    // 19-point 4th-order compact Mehrstellen operator: L_19 phi = -B_19 rho
                    double neg_l19 = (24.0 - 4.0 * (cx + cy + cz) - 4.0 * (cx * cy + cy * cz + cz * cx)) / (6.0 * h2);
                    double b19 = 0.5 + (cx + cy + cz) / 6.0;
                    green = b19 / neg_l19;
                case GreenKernel.SPECTRAL_EXACT:
                    double kxw = ks[kx];
                    double k2 = kxw * kxw + kyw * kyw + kzw * kzw;
                    green = 1.0 / k2;
                }

                fft3d::g_spec_grid[row_off + kx].re *= green;
                fft3d::g_spec_grid[row_off + kx].im *= green;
            }
        }
    }

    fft3d::c2r_3d();
    for (int i = 0; i < total; i++) {
        g_phi[i] = fft3d::g_real_grid[i];
    }
}
