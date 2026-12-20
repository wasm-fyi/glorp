module fresnel;

import cmath;

// 12-point Gauss-Legendre nodes and weights on [-1, 1]
const double[6] GL12_X = {
    0.125233408511468915472,
    0.367831498998180193753,
    0.587317954286617447297,
    0.769902674194304687037,
    0.904117256370474856678,
    0.981560634246719250691,
};

const double[6] GL12_W = {
    0.249147045813402785001,
    0.233492536538354808761,
    0.203167426723065921749,
    0.160078328543346226335,
    0.106939325995318430960,
    0.047175336386511827195,
};

// Chebyshev polynomial state for non-oscillating auxiliary functions f(x), g(x) on [1.8, 7.6]
struct FresnelCheb {
    bool initialized;
    double[20] coeff_f;
    double[20] coeff_g;
}

FresnelCheb g_cheb;

// Direct high-accuracy Fresnel C(x), S(x):
// - |x| <= 1.8: alternating Maclaurin power series
// - 1.8 < |x| <= 7.6: panelized 12-point Gauss-Legendre integration from 1.8
// - |x| > 7.6: asymptotic series for auxiliary functions f(x), g(x)
fn void fresnel_cs_direct(double x, double* out_c, double* out_s) {
    double sign = 1.0;
    double ax = x;
    if (ax < 0.0) {
        sign = -1.0;
        ax = -ax;
    }

    if (ax <= 1.8) {
        double z = cmath::HALF_PI * ax * ax;
        double z2 = z * z;
        double csum = 1.0;
        double ssum = z / 3.0;
        double cterm = 1.0;
        double sterm = z;
        for (int n = 1; n <= 16; n++) {
            cterm *= -z2 / ((double)(2 * n - 1) * (double)(2 * n));
            csum += cterm / (double)(4 * n + 1);
            sterm *= -z2 / ((double)(2 * n) * (double)(2 * n + 1));
            ssum += sterm / (double)(4 * n + 3);
        }
        *out_c = sign * ax * csum;
        *out_s = sign * ax * ssum;
        return;
    }

    if (ax <= 7.6) {
        // Compute C(1.8), S(1.8) via Maclaurin series
        double c0;
        double s0;
        fresnel_cs_direct(1.8, &c0, &s0);

        double span = ax - 1.8;
        int panels = (int)(span / 0.45) + 1;
        double h = span / (double)panels;
        double half_h = 0.5 * h;
        double c_acc = 0.0;
        double s_acc = 0.0;

        for (int p = 0; p < panels; p++) {
            double mid = 1.8 + ((double)p + 0.5) * h;
            double pc = 0.0;
            double ps = 0.0;
            for (int i = 0; i < 6; i++) {
                double dx = half_h * GL12_X[i];
                double tp = mid + dx;
                double tm = mid - dx;
                double sp;
                double cp;
                double sm;
                double cm;
                cmath::sincos(cmath::HALF_PI * tp * tp, &sp, &cp);
                cmath::sincos(cmath::HALF_PI * tm * tm, &sm, &cm);
                pc += GL12_W[i] * (cp + cm);
                ps += GL12_W[i] * (sp + sm);
            }
            c_acc += half_h * pc;
            s_acc += half_h * ps;
        }
        *out_c = sign * (c0 + c_acc);
        *out_s = sign * (s0 + s_acc);
        return;
    }

    // Asymptotic expansion for |x| > 7.6
    double z = cmath::PI * ax * ax;
    double inv_z2 = 1.0 / (z * z);
    double f = 1.0;
    double g = 1.0;
    double ft = 1.0;
    double gt = 1.0;
    for (int k = 1; k <= 8; k++) {
        double a = (double)(4 * k - 3);
        double b = (double)(4 * k - 1);
        ft *= -(a * b) * inv_z2;
        f += ft;
        double c = (double)(4 * k + 1);
        gt *= -(b * c) * inv_z2;
        g += gt;
    }
    f /= (cmath::PI * ax);
    g /= (cmath::PI * z * ax);

    double sv;
    double cv;
    cmath::sincos(0.5 * z, &sv, &cv);
    *out_c = sign * (0.5 + f * sv - g * cv);
    *out_s = sign * (0.5 - f * cv - g * sv);
}

fn void fresnel_init_cheb() {
    if (g_cheb.initialized) return;
    const int N = 20;
    double[20] ff;
    double[20] fg;
    const double U_MIN = 1.8 / 7.6;
    const double U_MAX = 1.0;
    for (int k = 0; k < N; k++) {
        double t = cmath::cos(cmath::PI * ((double)k + 0.5) / (double)N);
        double u = 0.5 * ((U_MAX - U_MIN) * t + (U_MIN + U_MAX));
        double x = 1.8 / u;
        double cx;
        double sx;
        fresnel_cs_direct(x, &cx, &sx);
        double dc = cx - 0.5;
        double ds = sx - 0.5;
        double sv;
        double cv;
        cmath::sincos(cmath::HALF_PI * x * x, &sv, &cv);
        ff[k] = dc * sv - ds * cv;
        fg[k] = -dc * cv - ds * sv;
    }
    double scale = 2.0 / (double)N;
    for (int j = 0; j < N; j++) {
        double sf = 0.0;
        double sg = 0.0;
        for (int k = 0; k < N; k++) {
            double c = cmath::cos(cmath::PI * (double)j * ((double)k + 0.5) / (double)N);
            sf += ff[k] * c;
            sg += fg[k] * c;
        }
        g_cheb.coeff_f[j] = sf * scale;
        g_cheb.coeff_g[j] = sg * scale;
    }
    g_cheb.initialized = true;
}

// Evaluates Fresnel C(x), S(x) using the Chebyshev series for f(x), g(x) on [1.8, 7.6]
// and direct series/asymptotic formulas elsewhere.
fn void fresnel_cs(double x, double* out_c, double* out_s) {
    double sign = x < 0.0 ? -1.0 : 1.0;
    double ax = cmath::fabs(x);
    if (ax > 1.8 && ax <= 7.6 && g_cheb.initialized) {
        const double U_MIN = 1.8 / 7.6;
        const double U_MAX = 1.0;
        double u = 1.8 / ax;
        double t = (2.0 * u - (U_MIN + U_MAX)) / (U_MAX - U_MIN);
        double t2 = 2.0 * t;
        // Clenshaw recurrence on smooth auxiliary f, g
        double df1 = 0.0;
        double df2 = 0.0;
        double dg1 = 0.0;
        double dg2 = 0.0;
        for (int j = 19; j >= 1; j--) {
            double nf = t2 * df1 - df2 + g_cheb.coeff_f[j];
            df2 = df1;
            df1 = nf;
            double ng = t2 * dg1 - dg2 + g_cheb.coeff_g[j];
            dg2 = dg1;
            dg1 = ng;
        }
        double f = t * df1 - df2 + 0.5 * g_cheb.coeff_f[0];
        double g = t * dg1 - dg2 + 0.5 * g_cheb.coeff_g[0];
        double sv;
        double cv;
        cmath::sincos(cmath::HALF_PI * ax * ax, &sv, &cv);
        *out_c = sign * (0.5 + f * sv - g * cv);
        *out_s = sign * (0.5 - f * cv - g * sv);
        return;
    }
    fresnel_cs_direct(x, out_c, out_s);
}

// Computes Generalized Fresnel moments:
//   X[k] = int_0^1 t^k cos((a/2) t^2 + b t + c) dt
//   Y[k] = int_0^1 t^k sin((a/2) t^2 + b t + c) dt
// for k = 0..nk-1 (1 <= nk <= 3).
fn void generalized_fresnel_cs(int nk, double a, double b, double c, double* x_out, double* y_out) {
    double abs_a = cmath::fabs(a);

    // Small-|a| regime: 12-point Gauss-Legendre quadrature avoids 1/a cancellation
    if (abs_a < 0.05) {
        for (int k = 0; k < nk; k++) {
            x_out[k] = 0.0;
            y_out[k] = 0.0;
        }
        double half_a = 0.5 * a;
        for (int i = 0; i < 6; i++) {
            double t1 = 0.5 * (1.0 + GL12_X[i]);
            double t2 = 0.5 * (1.0 - GL12_X[i]);
            double th1 = (half_a * t1 + b) * t1 + c;
            double th2 = (half_a * t2 + b) * t2 + c;
            double s1;
            double c1;
            double s2;
            double c2;
            cmath::sincos(th1, &s1, &c1);
            cmath::sincos(th2, &s2, &c2);
            double w = 0.5 * GL12_W[i];
            x_out[0] += w * (c1 + c2);
            y_out[0] += w * (s1 + s2);
            if (nk > 1) {
                x_out[1] += w * (t1 * c1 + t2 * c2);
                y_out[1] += w * (t1 * s1 + t2 * s2);
            }
            if (nk > 2) {
                x_out[2] += w * (t1 * t1 * c1 + t2 * t2 * c2);
                y_out[2] += w * (t1 * t1 * s1 + t2 * t2 * s2);
            }
        }
        return;
    }

    // Exact reduction to standard Fresnel C/S for |a| >= 0.05
    double aa = abs_a;
    double bb = a >= 0.0 ? b : -b;
    double cc = a >= 0.0 ? c : -c;

    double sqrt_a_pi = cmath::sqrt(aa / cmath::PI);
    double inv_sqrt_a_pi = 1.0 / sqrt_a_pi;
    double s0 = bb / cmath::sqrt(cmath::PI * aa);
    double s1 = sqrt_a_pi + s0;

    double c_s0;
    double s_s0;
    double c_s1;
    double s_s1;
    fresnel_cs(s0, &c_s0, &s_s0);
    fresnel_cs(s1, &c_s1, &s_s1);

    double dc = c_s1 - c_s0;
    double ds = s_s1 - s_s0;
    double psi = cc - (bb * bb) / (2.0 * aa);
    double sp;
    double cp;
    cmath::sincos(psi, &sp, &cp);

    double x0 = inv_sqrt_a_pi * (cp * dc - sp * ds);
    double y0 = inv_sqrt_a_pi * (sp * dc + cp * ds);
    if (a < 0.0) {
        y0 = -y0;
    }
    x_out[0] = x0;
    y_out[0] = y0;

    if (nk > 1) {
        double s_end;
        double c_end;
        double s_beg;
        double c_beg;
        cmath::sincos(0.5 * a + b + c, &s_end, &c_end);
        cmath::sincos(c, &s_beg, &c_beg);
        double inv_a = 1.0 / a;
        double x1 = ((s_end - s_beg) - b * x0) * inv_a;
        double y1 = ((c_beg - c_end) - b * y0) * inv_a;
        x_out[1] = x1;
        y_out[1] = y1;
        if (nk > 2) {
            x_out[2] = ((s_end - y0) - b * x1) * inv_a;
            y_out[2] = ((x0 - c_end) - b * y1) * inv_a;
        }
    }
}
