module kdv;

import types;
import fft;

extern (C) @nogc nothrow {
    void rt_sincos(double x, double* s_out, double* c_out);
    double rt_sqrt(double x);
    double rt_sech2(double x);
}

private C64 cmul(C64 a, C64 b) @nogc nothrow {
    return C64(a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re);
}

void initSpectralOperators(ref KdvWorkspace ws, double dt) @nogc nothrow {
    double dk = TWO_PI / DOMAIN_L;
    size_t cutoff = N_GRID / 3; // 2/3 dealiasing threshold (85)

    for (size_t i = 0; i < N_GRID; i++) {
        long mode = (i <= N_GRID / 2) ? cast(long)i : (cast(long)i - cast(long)N_GRID);
        long abs_mode = (mode < 0) ? -mode : mode;
        double k = cast(double)mode * dk;
        ws.k_wave[i] = k;
        ws.dealias_mask[i] = (cast(size_t)abs_mode < cutoff) ? 1 : 0;

        // Exact dispersion propagator exp(+i * k^3 * dt / 2) and exp(+i * k^3 * dt)
        double k3 = k * k * k;
        double s_half = 0.0, c_half = 0.0;
        double s_full = 0.0, c_full = 0.0;
        rt_sincos(k3 * dt * 0.5, &s_half, &c_half);
        rt_sincos(k3 * dt, &s_full, &c_full);
        ws.exp_half[i] = C64(c_half, s_half);
        ws.exp_full[i] = C64(c_full, s_full);
    }
}

/// Evaluates 2/3-dealiased nonlinear advection operator:
///   N(u_hat)_k = -3 * i * k * dealias(FFT(IFFT(u_hat)^2))_k
private void evalNonlinear(ref KdvWorkspace ws, const(C64)* u_hat_in, C64* n_out) @nogc nothrow {
    fftInverse(ws, u_hat_in, ws.tmp_phys.ptr);
    for (size_t i = 0; i < N_GRID; i++) {
        double u = ws.tmp_phys[i].re;
        ws.tmp_phys[i] = C64(u * u, 0.0);
    }
    fftForward(ws, ws.tmp_phys.ptr, ws.tmp_hat.ptr);

    for (size_t k = 0; k < N_GRID; k++) {
        if (ws.dealias_mask[k] == 0) {
            n_out[k] = C64(0.0, 0.0);
        } else {
            // -3 * i * k * (re + i * im) = (3 * k * im) + i * (-3 * k * re)
            double scale = 3.0 * ws.k_wave[k];
            C64 v = ws.tmp_hat[k];
            n_out[k] = C64(scale * v.im, -scale * v.re);
        }
    }
}

void stepIFRK4(ref KdvWorkspace ws, double dt) @nogc nothrow {
    // k1 = dt * N(u_hat)
    evalNonlinear(ws, ws.u_hat.ptr, ws.k1.ptr);
    for (size_t i = 0; i < N_GRID; i++) {
        ws.k1[i].re *= dt;
        ws.k1[i].im *= dt;
        C64 half_step = C64(ws.u_hat[i].re + 0.5 * ws.k1[i].re, ws.u_hat[i].im + 0.5 * ws.k1[i].im);
        ws.stage_hat[i] = cmul(ws.exp_half[i], half_step);
    }

    // k2 = dt * N(exp_half * (u_hat + 0.5 * k1))
    evalNonlinear(ws, ws.stage_hat.ptr, ws.k2.ptr);
    for (size_t i = 0; i < N_GRID; i++) {
        ws.k2[i].re *= dt;
        ws.k2[i].im *= dt;
        C64 eu = cmul(ws.exp_half[i], ws.u_hat[i]);
        ws.stage_hat[i] = C64(eu.re + 0.5 * ws.k2[i].re, eu.im + 0.5 * ws.k2[i].im);
    }

    // k3 = dt * N(exp_half * u_hat + 0.5 * k2)
    evalNonlinear(ws, ws.stage_hat.ptr, ws.k3.ptr);
    for (size_t i = 0; i < N_GRID; i++) {
        ws.k3[i].re *= dt;
        ws.k3[i].im *= dt;
        C64 e2u = cmul(ws.exp_full[i], ws.u_hat[i]);
        C64 ek3 = cmul(ws.exp_half[i], ws.k3[i]);
        ws.stage_hat[i] = C64(e2u.re + ek3.re, e2u.im + ek3.im);
    }

    // k4 = dt * N(exp_full * u_hat + exp_half * k3)
    evalNonlinear(ws, ws.stage_hat.ptr, ws.k4.ptr);
    for (size_t i = 0; i < N_GRID; i++) {
        if (ws.dealias_mask[i] == 0) {
            ws.u_hat[i] = C64(0.0, 0.0);
        } else {
            ws.k4[i].re *= dt;
            ws.k4[i].im *= dt;
            C64 e2u = cmul(ws.exp_full[i], ws.u_hat[i]);
            C64 e2k1 = cmul(ws.exp_full[i], ws.k1[i]);
            C64 ek23 = cmul(ws.exp_half[i], C64(ws.k2[i].re + ws.k3[i].re, ws.k2[i].im + ws.k3[i].im));
            double rx = e2u.re + (e2k1.re + 2.0 * ek23.re + ws.k4[i].re) / 6.0;
            double ix = e2u.im + (e2k1.im + 2.0 * ek23.im + ws.k4[i].im) / 6.0;
            ws.u_hat[i] = C64(rx, ix);
        }
    }
}

void seedSoliton(ref KdvWorkspace ws, double c, double x0, bool add) @nogc nothrow {
    double dx = DOMAIN_L / cast(double)N_GRID;
    double half_sqrt_c = 0.5 * rt_sqrt(c);
    double amp = 0.5 * c;
    for (size_t i = 0; i < N_GRID; i++) {
        double x = cast(double)i * dx;
        // Periodic wrapped distance to x0
        double d = x - x0;
        if (d > 0.5 * DOMAIN_L) d -= DOMAIN_L;
        if (d < -0.5 * DOMAIN_L) d += DOMAIN_L;
        double val = amp * rt_sech2(half_sqrt_c * d);
        if (add) {
            ws.u_phys[i].re += val;
        } else {
            ws.u_phys[i] = C64(val, 0.0);
        }
    }
}

KdvInvariants computeInvariants(ref KdvWorkspace ws) @nogc nothrow {
    fftInverse(ws, ws.u_hat.ptr, ws.u_phys.ptr);

    // Compute u_x via spectral derivative i * k * u_hat
    for (size_t k = 0; k < N_GRID; k++) {
        double kw = ws.k_wave[k];
        C64 v = ws.u_hat[k];
        ws.tmp_hat[k] = C64(-kw * v.im, kw * v.re);
    }
    fftInverse(ws, ws.tmp_hat.ptr, ws.tmp_phys.ptr);

    double dx = DOMAIN_L / cast(double)N_GRID;
    double i1 = 0.0;
    double i2 = 0.0;
    double i3 = 0.0;
    double peak = 0.0;

    for (size_t i = 0; i < N_GRID; i++) {
        double u = ws.u_phys[i].re;
        double ux = ws.tmp_phys[i].re;
        i1 += u * dx;
        i2 += u * u * dx;
        i3 += (0.5 * ux * ux - u * u * u) * dx;
        if (u > peak) peak = u;
    }

    return KdvInvariants(i1, i2, i3, peak);
}
