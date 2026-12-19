module potential;

import math_util;
import fft;

// 1D Grid parameters (atomic units: hbar = 1, m = 1)
const double L1D = 24.0;
const double DX1D = L1D / (double)fft::N1D;
const double DT1D = 0.04;

// 2D Grid parameters
const int TOTAL_2D = fft::N2D * fft::N2D;
const double L2D = 16.0;
const double DX2D = L2D / (double)fft::N2D;
const double DT2D = 0.035;

double[fft::N1D] v1d;
double[fft::N1D] v1d_half_re;
double[fft::N1D] v1d_half_im;
double[fft::N1D] k1d_half_val;
double[fft::N1D] t1d_full_re;
double[fft::N1D] t1d_full_im;

double[TOTAL_2D] v2d;
double[TOTAL_2D] v2d_half_re;
double[TOTAL_2D] v2d_half_im;
double[TOTAL_2D] k2d_val;
double[TOTAL_2D] t2d_full_re;
double[TOTAL_2D] t2d_full_im;

fn void setup_1d_operators() {
    double dk = math_util::TWO_PI / L1D;
    for (int i = 0; i < fft::N1D; i++) {
        double x = ((double)i - 0.5 * (double)fft::N1D) * DX1D;
        // Asymmetric double-well + central Gaussian tunneling barrier + soft walls
        double well_pos = 3.2;
        double dw = 0.045 * (x * x - well_pos * well_pos) * (x * x - well_pos * well_pos) * 0.12;
        double asym = 0.055 * x;
        double barrier = 3.8 * math_util::exp_d(-(x * x) / (2.0 * 0.55 * 0.55));
        double cap = 0.0;
        if (math_util::fabs_d(x) > 9.5) {
            double ex = math_util::fabs_d(x) - 9.5;
            cap = 0.8 * ex * ex;
        }
        double v = dw + asym + barrier + cap;
        v1d[i] = v;

        double phase_v = -0.5 * v * DT1D;
        v1d_half_re[i] = math_util::cos_d(phase_v);
        v1d_half_im[i] = math_util::sin_d(phase_v);

        int ki = i <= (fft::N1D / 2) ? i : (i - fft::N1D);
        double k = (double)ki * dk;
        double kinetic = 0.5 * k * k;
        k1d_half_val[i] = kinetic;
        double phase_t = -kinetic * DT1D;
        t1d_full_re[i] = math_util::cos_d(phase_t);
        t1d_full_im[i] = math_util::sin_d(phase_t);
    }
}

fn void setup_2d_operators() {
    double dk = math_util::TWO_PI / L2D;
    for (int y = 0; y < fft::N2D; y++) {
        double py = ((double)y - 0.5 * (double)fft::N2D) * DX2D;
        int ky_i = y <= (fft::N2D / 2) ? y : (y - fft::N2D);
        double ky = (double)ky_i * dk;

        for (int x = 0; x < fft::N2D; x++) {
            double px = ((double)x - 0.5 * (double)fft::N2D) * DX2D;
            int kx_i = x <= (fft::N2D / 2) ? x : (x - fft::N2D);
            double kx = (double)kx_i * dk;

            int idx = y * fft::N2D + x;

            // Harmonic trap in Y + double-well in X + double-slit barrier at x=0
            double trap_y = 0.14 * py * py;
            double dw_x = 0.018 * (px * px - 6.25) * (px * px - 6.25);
            double wall_x = math_util::exp_d(-(px * px) / (2.0 * 0.42 * 0.42));
            double slit1 = math_util::exp_d(-((py - 1.5) * (py - 1.5)) / (2.0 * 0.55 * 0.55));
            double slit2 = math_util::exp_d(-((py + 1.5) * (py + 1.5)) / (2.0 * 0.55 * 0.55));
            double slits = 1.0 - 0.88 * (slit1 + slit2);
            if (slits < 0.0) slits = 0.0;

            double v = trap_y + dw_x + 7.5 * wall_x * slits;
            v2d[idx] = v;

            double phase_v = -0.5 * v * DT2D;
            v2d_half_re[idx] = math_util::cos_d(phase_v);
            v2d_half_im[idx] = math_util::sin_d(phase_v);

            double kinetic = 0.5 * (kx * kx + ky * ky);
            k2d_val[idx] = kinetic;
            double phase_t = -kinetic * DT2D;
            t2d_full_re[idx] = math_util::cos_d(phase_t);
            t2d_full_im[idx] = math_util::sin_d(phase_t);
        }
    }
}
