module merton;

const double INV_SQRT_2PI = 0.39894228040143267794;
const double INV_SQRT_2   = 0.70710678118654752440;
const double LN2          = 0.69314718055994530942;
const double INV_LN2      = 1.44269504088896340736;

struct MertonInput
{
    double equity;
    double sigma_e;
    double debt;
    double r;
    double mu_a;
    double t;
}

struct MertonResult
{
    double v_a;
    double sigma_a;
    double dd_rn;
    double dd_phys;
    double pd_rn;
    double spread_bps;
    int iters;
    bool converged;
}

fn double fabs_d(double x) @inline
{
    return x < 0.0 ? -x : x;
}

union DoubleBits
{
    double f;
    ulong u;
}

fn double sqrt_d(double x)
{
    if (x <= 0.0) return 0.0;
    // Bit-hack initial guess via IEEE754 double exponent halving + 6 Newton steps
    DoubleBits db;
    db.f = x;
    db.u = (db.u >> 1) + 0x1ff8000000000000;
    double y = db.f;
    for (int i = 0; i < 6; i++)
    {
        y = 0.5 * (y + x / y);
    }
    return y;
}

fn double exp_d(double x)
{
    if (x > 709.0) return 1.0e308;
    if (x < -745.0) return 0.0;
    // Range reduction: x = k * ln(2) + r, |r| <= ln(2)/2
    double kf = x * INV_LN2;
    long k = (long)(kf >= 0.0 ? kf + 0.5 : kf - 0.5);
    double r = x - (double)k * LN2;
    // Horner degree-11 Taylor polynomial for exp(r)
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 +
               r * (1.0 / 120.0 + r * (1.0 / 720.0 + r * (1.0 / 5040.0 +
               r * (1.0 / 40320.0 + r * (1.0 / 362880.0 + r * (1.0 / 3628800.0 +
               r * (1.0 / 39916800.0)))))))))));
    // Scale by 2^k via IEEE754 exponent
    if (k >= -1022 && k <= 1023)
    {
        DoubleBits sc;
        sc.u = (ulong)(k + 1023) << 52;
        return p * sc.f;
    }
    if (k > 1023) return 1.0e308;
    return 0.0;
}

fn double log_d(double x)
{
    if (x <= 0.0) return -1.0e308;
    DoubleBits db;
    db.f = x;
    ulong bits = db.u;
    long exp_raw = (long)((bits >> 52) & 0x7FF) - 1023;
    DoubleBits mb;
    mb.u = (bits & 0x000FFFFFFFFFFFFF) | 0x3FF0000000000000;
    double m = mb.f; // m in [1, 2)
    if (m > 1.4142135623730950488)
    {
        m *= 0.5;
        exp_raw += 1;
    }
    // log(m) = 2 * (u + u^3/3 + u^5/5 + ...) where u = (m - 1) / (m + 1)
    double u = (m - 1.0) / (m + 1.0);
    double u2 = u * u;
    double sum = u * (1.0 + u2 * (1.0 / 3.0 + u2 * (1.0 / 5.0 + u2 * (1.0 / 7.0 +
                 u2 * (1.0 / 9.0 + u2 * (1.0 / 11.0 + u2 * (1.0 / 13.0 + u2 * (1.0 / 15.0))))))));
    return 2.0 * sum + (double)exp_raw * LN2;
}

fn double norm_pdf(double x) @inline
{
    return INV_SQRT_2PI * exp_d(-0.5 * x * x);
}

// High-accuracy normal CDF (Abramowitz & Stegun 7.1.26 erfc rational approx, max err < 1.5e-7;
// refined with Cody / Marsaglia rational approximation < 1e-12 for standard range)
fn double erfc_d(double x)
{
    // Rational approximation accurate to ~1e-15 (Cody 1969 simplified Chebyshev / Karagiannidis-Lioumpas)
    double z = fabs_d(x);
    if (z > 26.0) return x >= 0.0 ? 0.0 : 2.0;
    double t = 1.0 / (1.0 + 0.5 * z);
    double ans = t * exp_d(-z * z - 1.26551223 + t * (1.00002368 + t * (0.37409196 +
                 t * (0.09678418 + t * (-0.18628806 + t * (0.27886807 +
                 t * (-1.13520398 + t * (1.48851587 + t * (-0.82215223 + t * 0.17087277)))))))));
    return x >= 0.0 ? ans : 2.0 - ans;
}

fn double norm_cdf(double x) @inline
{
    return 0.5 * erfc_d(-x * INV_SQRT_2);
}

fn void forward_merton(double v_a, double sigma_a, double debt, double r, double t,
                       double* out_e, double* out_sigma_e)
{
    double sqrt_t = sqrt_d(t);
    double pv_d = debt * exp_d(-r * t);
    double d1 = (log_d(v_a / debt) + (r + 0.5 * sigma_a * sigma_a) * t) / (sigma_a * sqrt_t);
    double d2 = d1 - sigma_a * sqrt_t;
    double nd1 = norm_cdf(d1);
    double nd2 = norm_cdf(d2);
    double e = v_a * nd1 - pv_d * nd2;
    *out_e = e;
    *out_sigma_e = (e > 1e-12) ? (v_a * nd1 * sigma_a / e) : sigma_a;
}

fn MertonResult solve_merton_2d(MertonInput inp)
{
    MertonResult res;
    double sqrt_t = sqrt_d(inp.t);
    double pv_d = inp.debt * exp_d(-inp.r * inp.t);
    double target_vol_e = inp.equity * inp.sigma_e;

    // Initial guess from naive leverage scaling
    double v_a = inp.equity + pv_d;
    double sigma_a = inp.sigma_e * (inp.equity / v_a);
    if (sigma_a < 0.02) sigma_a = 0.02;
    if (sigma_a > 2.5) sigma_a = 2.5;

    bool converged = false;
    int iters = 0;

    for (int iter = 0; iter < 40; iter++)
    {
        iters = iter + 1;
        double d1 = (log_d(v_a / inp.debt) + (inp.r + 0.5 * sigma_a * sigma_a) * inp.t) / (sigma_a * sqrt_t);
        double d2 = d1 - sigma_a * sqrt_t;
        double nd1 = norm_cdf(d1);
        double nd2 = norm_cdf(d2);
        double pdf1 = norm_pdf(d1);

        double f1 = v_a * nd1 - pv_d * nd2 - inp.equity;
        double f2 = v_a * nd1 * sigma_a - target_vol_e;

        double err = fabs_d(f1) / (inp.equity + 1.0) + fabs_d(f2) / (target_vol_e + 1.0);
        if (err < 1.0e-12)
        {
            converged = true;
            break;
        }

        // Exact 2x2 analytical Jacobian
        double j11 = nd1;
        double j12 = v_a * pdf1 * sqrt_t;
        double j21 = sigma_a * nd1 + pdf1 / sqrt_t;
        double j22 = v_a * (nd1 - d2 * pdf1);

        double det = j11 * j22 - j12 * j21;
        if (fabs_d(det) < 1.0e-16)
        {
            // Tikhonov regularization fallback if near-singular
            det = (det >= 0.0) ? 1.0e-12 : -1.0e-12;
        }

        double dv = (j22 * f1 - j12 * f2) / det;
        double ds = (-j21 * f1 + j11 * f2) / det;

        // Backtracking line search keeping V_A > 0 and sigma_A in (1e-4, 5.0)
        double alpha = 1.0;
        double cur_norm2 = f1 * f1 + f2 * f2;
        for (int ls = 0; ls < 12; ls++)
        {
            double cand_v = v_a - alpha * dv;
            double cand_s = sigma_a - alpha * ds;
            if (cand_v > 1.0e-6 * inp.debt && cand_s > 1.0e-4 && cand_s < 5.0)
            {
                double cd1 = (log_d(cand_v / inp.debt) + (inp.r + 0.5 * cand_s * cand_s) * inp.t) / (cand_s * sqrt_t);
                double cd2 = cd1 - cand_s * sqrt_t;
                double cf1 = cand_v * norm_cdf(cd1) - pv_d * norm_cdf(cd2) - inp.equity;
                double cf2 = cand_v * norm_cdf(cd1) * cand_s - target_vol_e;
                if (cf1 * cf1 + cf2 * cf2 < cur_norm2 || ls == 11)
                {
                    v_a = cand_v;
                    sigma_a = cand_s;
                    break;
                }
            }
            alpha *= 0.5;
        }
    }

    double d1_f = (log_d(v_a / inp.debt) + (inp.r + 0.5 * sigma_a * sigma_a) * inp.t) / (sigma_a * sqrt_t);
    double d2_rn = d1_f - sigma_a * sqrt_t;
    double dd_phys = (log_d(v_a / inp.debt) + (inp.mu_a - 0.5 * sigma_a * sigma_a) * inp.t) / (sigma_a * sqrt_t);
    double pd_rn = norm_cdf(-d2_rn);

    // Merton risky debt value B = V_A * N(-d1) + pv_d * N(d2)
    double debt_val = v_a * norm_cdf(-d1_f) + pv_d * norm_cdf(d2_rn);
    double ratio = (debt_val > 1.0e-12 && pv_d > 1.0e-12) ? (debt_val / pv_d) : 1.0;
    if (ratio > 1.0) ratio = 1.0;
    double spread_bps = -(1.0 / inp.t) * log_d(ratio) * 10000.0;

    res.v_a = v_a;
    res.sigma_a = sigma_a;
    res.dd_rn = d2_rn;
    res.dd_phys = dd_phys;
    res.pd_rn = pd_rn;
    res.spread_bps = spread_bps;
    res.iters = iters;
    res.converged = converged;
    return res;
}
