module split_step;

import math_util;
import fft;
import potential;

double[fft::N1D] psi1d_re;
double[fft::N1D] psi1d_im;

double[potential::TOTAL_2D] psi2d_re;
double[potential::TOTAL_2D] psi2d_im;

struct SimObservables {
    double norm1d;
    double tunnel_prob_1d;
    double mean_x_1d;
    double spread_x_1d;
    double energy_1d;
    double norm2d;
    double tunnel_prob_2d;
    double mean_x_2d;
    double mean_y2_2d;
    double energy_2d;
}

fn void apply_complex_phase_simd(double* re, double* im, double* ph_re, double* ph_im, int count) {
    // Process 2 complex samples at a time with SIMD128 double[<2>] lanes
    for (int i = 0; i < count; i += 2) {
        double[<2>] ar = { re[i], re[i + 1] };
        double[<2>] ai = { im[i], im[i + 1] };
        double[<2>] br = { ph_re[i], ph_re[i + 1] };
        double[<2>] bi = { ph_im[i], ph_im[i + 1] };

        double[<2>] out_r = ar * br - ai * bi;
        double[<2>] out_i = ar * bi + ai * br;

        re[i] = out_r[0];
        re[i + 1] = out_r[1];
        im[i] = out_i[0];
        im[i + 1] = out_i[1];
    }
}

fn void init_wavepacket_1d() {
    double x0 = -3.1;
    double sigma = 0.85;
    double k0 = 1.95;
    double norm_sq = 0.0;

    for (int i = 0; i < fft::N1D; i++) {
        double x = ((double)i - 0.5 * (double)fft::N1D) * potential::DX1D;
        double dx = x - x0;
        double env = math_util::exp_d(-(dx * dx) / (4.0 * sigma * sigma));
        double phase = k0 * x;
        double re = env * math_util::cos_d(phase);
        double im = env * math_util::sin_d(phase);
        psi1d_re[i] = re;
        psi1d_im[i] = im;
        norm_sq += (re * re + im * im) * potential::DX1D;
    }

    double inv_norm = 1.0 / math_util::sqrt_d(norm_sq);
    double[<2>] s = { inv_norm, inv_norm };
    for (int i = 0; i < fft::N1D; i += 2) {
        double[<2>] r = { psi1d_re[i], psi1d_re[i + 1] };
        double[<2>] imv = { psi1d_im[i], psi1d_im[i + 1] };
        r *= s;
        imv *= s;
        psi1d_re[i] = r[0];
        psi1d_re[i + 1] = r[1];
        psi1d_im[i] = imv[0];
        psi1d_im[i + 1] = imv[1];
    }
}

fn void init_wavepacket_2d() {
    double x0 = -2.4;
    double y0 = 0.15;
    double sigma = 0.9;
    double kx0 = 2.3;
    double norm_sq = 0.0;
    double dA = potential::DX2D * potential::DX2D;

    for (int y = 0; y < fft::N2D; y++) {
        double py = ((double)y - 0.5 * (double)fft::N2D) * potential::DX2D;
        double dy = py - y0;
        for (int x = 0; x < fft::N2D; x++) {
            double px = ((double)x - 0.5 * (double)fft::N2D) * potential::DX2D;
            double dx = px - x0;
            int idx = y * fft::N2D + x;

            double env = math_util::exp_d(-(dx * dx + dy * dy) / (4.0 * sigma * sigma));
            double phase = kx0 * px;
            double re = env * math_util::cos_d(phase);
            double im = env * math_util::sin_d(phase);
            psi2d_re[idx] = re;
            psi2d_im[idx] = im;
            norm_sq += (re * re + im * im) * dA;
        }
    }

    double inv_norm = 1.0 / math_util::sqrt_d(norm_sq);
    double[<2>] s = { inv_norm, inv_norm };
    for (int i = 0; i < potential::TOTAL_2D; i += 2) {
        double[<2>] r = { psi2d_re[i], psi2d_re[i + 1] };
        double[<2>] imv = { psi2d_im[i], psi2d_im[i + 1] };
        r *= s;
        imv *= s;
        psi2d_re[i] = r[0];
        psi2d_re[i + 1] = r[1];
        psi2d_im[i] = imv[0];
        psi2d_im[i + 1] = imv[1];
    }
}

fn ulong run_simulation(SimObservables* obs) {
    fft::init_tables();
    potential::setup_1d_operators();
    potential::setup_2d_operators();
    init_wavepacket_1d();
    init_wavepacket_2d();

    ulong h = math_util::fnv1a_init();

    // 1D Strang split-step propagation (160 steps)
    for (int step = 0; step < 160; step++) {
        apply_complex_phase_simd(&psi1d_re[0], &psi1d_im[0], &potential::v1d_half_re[0], &potential::v1d_half_im[0], fft::N1D);
        fft::fft1d(&psi1d_re[0], &psi1d_im[0], 0);
        apply_complex_phase_simd(&psi1d_re[0], &psi1d_im[0], &potential::t1d_full_re[0], &potential::t1d_full_im[0], fft::N1D);
        fft::fft1d(&psi1d_re[0], &psi1d_im[0], 1);
        apply_complex_phase_simd(&psi1d_re[0], &psi1d_im[0], &potential::v1d_half_re[0], &potential::v1d_half_im[0], fft::N1D);

        if ((step & 15) == 15) {
            double p_right = 0.0;
            for (int i = fft::N1D / 2; i < fft::N1D; i++) {
                double d = psi1d_re[i] * psi1d_re[i] + psi1d_im[i] * psi1d_im[i];
                p_right += d * potential::DX1D;
            }
            h = math_util::fnv1a_quant(h, p_right, 1e9);
        }
    }

    // Measure 1D observables
    double norm1 = 0.0;
    double tun1 = 0.0;
    double mx1 = 0.0;
    double mx2 = 0.0;
    double pot_e1 = 0.0;
    for (int i = 0; i < fft::N1D; i++) {
        double x = ((double)i - 0.5 * (double)fft::N1D) * potential::DX1D;
        double dens = (psi1d_re[i] * psi1d_re[i] + psi1d_im[i] * psi1d_im[i]) * potential::DX1D;
        norm1 += dens;
        if (x >= 0.0) tun1 += dens;
        mx1 += x * dens;
        mx2 += x * x * dens;
        pot_e1 += potential::v1d[i] * dens;
    }

    // Kinetic energy via forward FFT (preserving psi1d by copying? Transform forward then inverse!)
    fft::fft1d(&psi1d_re[0], &psi1d_im[0], 0);
    double kin_e1 = 0.0;
    double k_norm = potential::DX1D / (double)fft::N1D;
    for (int i = 0; i < fft::N1D; i++) {
        double kdens = (psi1d_re[i] * psi1d_re[i] + psi1d_im[i] * psi1d_im[i]) * k_norm;
        kin_e1 += potential::k1d_half_val[i] * kdens;
    }
    fft::fft1d(&psi1d_re[0], &psi1d_im[0], 1);

    obs.norm1d = norm1;
    obs.tunnel_prob_1d = tun1;
    obs.mean_x_1d = mx1;
    double var1 = mx2 - mx1 * mx1;
    obs.spread_x_1d = var1 > 0.0 ? math_util::sqrt_d(var1) : 0.0;
    obs.energy_1d = pot_e1 + kin_e1;

    // 2D Strang split-step propagation (36 steps)
    for (int step = 0; step < 36; step++) {
        apply_complex_phase_simd(&psi2d_re[0], &psi2d_im[0], &potential::v2d_half_re[0], &potential::v2d_half_im[0], potential::TOTAL_2D);
        fft::fft2d(&psi2d_re[0], &psi2d_im[0], 0);
        apply_complex_phase_simd(&psi2d_re[0], &psi2d_im[0], &potential::t2d_full_re[0], &potential::t2d_full_im[0], potential::TOTAL_2D);
        fft::fft2d(&psi2d_re[0], &psi2d_im[0], 1);
        apply_complex_phase_simd(&psi2d_re[0], &psi2d_im[0], &potential::v2d_half_re[0], &potential::v2d_half_im[0], potential::TOTAL_2D);
    }

    double norm2 = 0.0;
    double tun2 = 0.0;
    double mx2d = 0.0;
    double my2d = 0.0;
    double pot_e2 = 0.0;
    double dA = potential::DX2D * potential::DX2D;
    for (int y = 0; y < fft::N2D; y++) {
        double py = ((double)y - 0.5 * (double)fft::N2D) * potential::DX2D;
        for (int x = 0; x < fft::N2D; x++) {
            double px = ((double)x - 0.5 * (double)fft::N2D) * potential::DX2D;
            int idx = y * fft::N2D + x;
            double dens = (psi2d_re[idx] * psi2d_re[idx] + psi2d_im[idx] * psi2d_im[idx]) * dA;
            norm2 += dens;
            if (px >= 0.0) tun2 += dens;
            mx2d += px * dens;
            my2d += py * py * dens;
            pot_e2 += potential::v2d[idx] * dens;
        }
    }

    fft::fft2d(&psi2d_re[0], &psi2d_im[0], 0);
    double kin_e2 = 0.0;
    double k_norm2 = dA / (double)potential::TOTAL_2D;
    for (int i = 0; i < potential::TOTAL_2D; i++) {
        double kdens = (psi2d_re[i] * psi2d_re[i] + psi2d_im[i] * psi2d_im[i]) * k_norm2;
        kin_e2 += potential::k2d_val[i] * kdens;
    }

    obs.norm2d = norm2;
    obs.tunnel_prob_2d = tun2;
    obs.mean_x_2d = mx2d;
    obs.mean_y2_2d = my2d;
    obs.energy_2d = pot_e2 + kin_e2;

    h = math_util::fnv1a_quant(h, obs.norm1d, 1e9);
    h = math_util::fnv1a_quant(h, obs.tunnel_prob_1d, 1e9);
    h = math_util::fnv1a_quant(h, obs.mean_x_1d, 1e9);
    h = math_util::fnv1a_quant(h, obs.spread_x_1d, 1e9);
    h = math_util::fnv1a_quant(h, obs.energy_1d, 1e8);
    h = math_util::fnv1a_quant(h, obs.norm2d, 1e9);
    h = math_util::fnv1a_quant(h, obs.tunnel_prob_2d, 1e9);
    h = math_util::fnv1a_quant(h, obs.mean_x_2d, 1e9);
    h = math_util::fnv1a_quant(h, obs.mean_y2_2d, 1e9);
    h = math_util::fnv1a_quant(h, obs.energy_2d, 1e8);

    // Sample final 1D and 2D density profiles
    for (int i = 0; i < fft::N1D; i += 8) {
        double dens = psi1d_re[i] * psi1d_re[i] + psi1d_im[i] * psi1d_im[i];
        h = math_util::fnv1a_quant(h, dens, 1e9);
    }
    for (int i = 0; i < potential::TOTAL_2D; i += 16) {
        double dens = psi2d_re[i] * psi2d_re[i] + psi2d_im[i] * psi2d_im[i];
        h = math_util::fnv1a_quant(h, dens, 1e9);
    }

    return h;
}
