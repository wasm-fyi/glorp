module math_fx;

const double INV_SQRT_2PI = 0.39894228040143267794;
const double SQRT_2 = 1.41421356237309504880;
const double INV_SQRT_2 = 0.70710678118654752440;
const double LN_2 = 0.69314718055994530942;
const double INV_LN_2 = 1.44269504088896340736;

union F64Bits
{
    double d;
    ulong u;
}

fn double fabs_p(double x) @inline
{
    return x < 0.0 ? -x : x;
}

fn double fmax_p(double a, double b) @inline
{
    return a > b ? a : b;
}

fn double fmin_p(double a, double b) @inline
{
    return a < b ? a : b;
}

fn double sqrt_p(double x)
{
    if (x <= 0.0) return 0.0;
    F64Bits b;
    b.d = x;
    b.u = (b.u >> 1) + 0x1FF8000000000000UL;
    double y = b.d;
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    return y;
}

fn double exp_p(double x)
{
    if (x < -700.0) return 0.0;
    if (x > 700.0) return 1e304;
    long k = (long)(x * INV_LN_2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - (double)k * LN_2;
    // Degree-9 Taylor polynomial on [-ln2/2, ln2/2]
    double p = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0
        + r * (1.0 / 120.0 + r * (1.0 / 720.0 + r * (1.0 / 5040.0 + r * (1.0 / 40320.0 + r / 362880.0))))))));
    // Scale by 2^k via IEEE-754 bit exponent shift
    F64Bits b;
    b.d = p;
    long bits = (long)b.u;
    long exp_bits = ((bits >> 52) & 0x7FFL) + k;
    if (exp_bits <= 0) return 0.0;
    if (exp_bits >= 0x7FF) return 1e304;
    b.u = ((ulong)bits & 0x800FFFFFFFFFFFFFUL) | ((ulong)exp_bits << 52);
    return b.d;
}

fn double ln_p(double x)
{
    if (x <= 1e-300) return -690.7755278982137;
    F64Bits b;
    b.d = x;
    ulong bits = b.u;
    long k = (long)((bits >> 52) & 0x7FFUL) - 1023L;
    b.u = (bits & 0x000FFFFFFFFFFFFFUL) | 0x3FF0000000000000UL;
    double m = b.d; // in [1, 2)
    if (m > SQRT_2)
    {
        m *= 0.5;
        k += 1;
    }
    double y = (m - 1.0) / (m + 1.0);
    double y2 = y * y;
    double lnm = 2.0 * y * (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0
        + y2 * (1.0 / 9.0 + y2 * (1.0 / 11.0 + y2 / 13.0))))));
    return lnm + (double)k * LN_2;
}

fn double pow_p(double base, double ex) @inline
{
    if (base <= 0.0) return 0.0;
    return exp_p(ex * ln_p(base));
}

fn double norm_pdf(double x) @inline
{
    return INV_SQRT_2PI * exp_p(-0.5 * x * x);
}

// High-accuracy Abramowitz-Stegun / Cody erf-based normal CDF
fn double norm_cdf(double x)
{
    if (x < -10.0) return 0.0;
    if (x > 10.0) return 1.0;
    double ax = fabs_p(x);
    double t = 1.0 / (1.0 + 0.2316419 * ax);
    double poly = t * (0.319381530
        + t * (-0.356563782
        + t * (1.781477937
        + t * (-1.821255978
        + t * 1.330274429))));
    double tail = norm_pdf(ax) * poly;
    return x >= 0.0 ? (1.0 - tail) : tail;
}

// Acklam inverse normal CDF + 1 Halley step for near-machine precision
fn double norm_invcdf(double p)
{
    if (p <= 1e-15) return -8.0;
    if (p >= 1.0 - 1e-15) return 8.0;

    const double A1 = -3.969683028665376e+01;
    const double A2 =  2.209460984245205e+02;
    const double A3 = -2.759285104469687e+02;
    const double A4 =  1.383577518672690e+02;
    const double A5 = -3.066479806614716e+01;
    const double A6 =  2.506628277459239e+00;

    const double B1 = -5.447609879822406e+01;
    const double B2 =  1.615858368580409e+02;
    const double B3 = -1.556989798598866e+02;
    const double B4 =  6.680131188771972e+01;
    const double B5 = -1.328068155288572e+01;

    const double C1 = -7.784894002430293e-03;
    const double C2 = -3.223964580411365e-01;
    const double C3 = -2.400758277161838e+00;
    const double C4 = -2.549732539343734e+00;
    const double C5 =  4.374664141464968e+00;
    const double C6 =  2.938163982698783e+00;

    const double D1 =  7.784695709041462e-03;
    const double D2 =  3.224671290700398e-01;
    const double D3 =  2.445134137142996e+00;
    const double D4 =  3.754408661907416e+00;

    const double P_LOW  = 0.02425;
    const double P_HIGH = 1.0 - P_LOW;

    double x = 0.0;
    if (p < P_LOW)
    {
        double q = sqrt_p(-2.0 * ln_p(p));
        x = (((((C1 * q + C2) * q + C3) * q + C4) * q + C5) * q + C6)
            / ((((D1 * q + D2) * q + D3) * q + D4) * q + 1.0);
    }
    else if (p <= P_HIGH)
    {
        double q = p - 0.5;
        double r = q * q;
        x = (((((A1 * r + A2) * r + A3) * r + A4) * r + A5) * r + A6) * q
            / (((((B1 * r + B2) * r + B3) * r + B4) * r + B5) * r + 1.0);
    }
    else
    {
        double q = sqrt_p(-2.0 * ln_p(1.0 - p));
        x = -(((((C1 * q + C2) * q + C3) * q + C4) * q + C5) * q + C6)
            / ((((D1 * q + D2) * q + D3) * q + D4) * q + 1.0);
    }

    // One Halley refinement step
    double err = norm_cdf(x) - p;
    double pdf = norm_pdf(x);
    if (pdf > 1e-18)
    {
        double u = err / pdf;
        x -= u / (1.0 + 0.5 * x * u);
    }
    return x;
}

struct GkGreeks
{
    double price;
    double delta;
    double vega;
    double vanna;
    double volga;
}

// Garman-Kohlhagen analytical FX European option price and 2nd-order cross-Greeks
// is_call: +1.0 for call, -1.0 for put
fn GkGreeks gk_price_greeks(double spot, double strike, double rd, double rf, double t, double sigma, double is_call)
{
    double sqrt_t = sqrt_p(t);
    double sig_st = sigma * sqrt_t;
    double df_d = exp_p(-rd * t);
    double df_f = exp_p(-rf * t);
    double d1 = (ln_p(spot / strike) + (rd - rf + 0.5 * sigma * sigma) * t) / sig_st;
    double d2 = d1 - sig_st;

    double nd1 = norm_cdf(is_call * d1);
    double nd2 = norm_cdf(is_call * d2);
    double pdf_d1 = norm_pdf(d1);

    double price = is_call * (spot * df_f * nd1 - strike * df_d * nd2);
    double delta = is_call * df_f * nd1;
    double vega = spot * df_f * pdf_d1 * sqrt_t;
    double vanna = (vega / spot) * (1.0 - d1 / sig_st);
    double volga = vega * (d1 * d2) / sigma;

    return { price, delta, vega, vanna, volga };
}

// Reiner-Rubinstein analytical Black-Scholes One-Touch (cash-at-expiry paying 1 unit domestic)
fn GkGreeks bs_onetouch_greeks(double spot, double barrier, double rd, double rf, double t, double sigma, bool up_barrier)
{
    double df_d = exp_p(-rd * t);
    double s2 = sigma * sigma;
    double sqrt_t = sqrt_p(t);
    double sig_st = sigma * sqrt_t;
    double mu = (rd - rf - 0.5 * s2) / s2;
    double eta = up_barrier ? -1.0 : 1.0;

    if ((up_barrier && spot >= barrier) || (!up_barrier && spot <= barrier))
    {
        return { df_d, 0.0, 0.0, 0.0, 0.0 };
    }

    double x2 = ln_p(spot / barrier) / sig_st + (mu + 1.0) * sig_st;
    double y2 = ln_p(barrier / spot) / sig_st + (mu + 1.0) * sig_st;
    double e1 = -eta * x2 + eta * sig_st;
    double e2 = -eta * y2 + eta * sig_st;

    double ratio_pow = pow_p(barrier / spot, 2.0 * mu);
    double n1 = norm_cdf(e1);
    double n2 = norm_cdf(e2);
    double price = df_d * (n1 + ratio_pow * n2);

    double ds = spot * 1e-4;
    double dv = 1e-4;

    double[3] sp = { spot - ds, spot, spot + ds };
    double[3] sg = { sigma - dv, sigma, sigma + dv };
    double[3][3] p;

    for (int i = 0; i < 3; i++)
    {
        for (int j = 0; j < 3; j++)
        {
            double ss = sg[j];
            double s2_ij = ss * ss;
            double sst_ij = ss * sqrt_t;
            double mu_ij = (rd - rf - 0.5 * s2_ij) / s2_ij;
            double x2_ij = ln_p(sp[i] / barrier) / sst_ij + (mu_ij + 1.0) * sst_ij;
            double y2_ij = ln_p(barrier / sp[i]) / sst_ij + (mu_ij + 1.0) * sst_ij;
            double rp_ij = pow_p(barrier / sp[i], 2.0 * mu_ij);
            p[i][j] = df_d * (norm_cdf(-eta * x2_ij + eta * sst_ij) + rp_ij * norm_cdf(-eta * y2_ij + eta * sst_ij));
        }
    }

    double delta = (p[2][1] - p[0][1]) / (2.0 * ds);
    double vega = (p[1][2] - p[1][0]) / (2.0 * dv);
    double volga = (p[1][2] - 2.0 * p[1][1] + p[1][0]) / (dv * dv);
    double vanna = (p[2][2] - p[2][0] - p[0][2] + p[0][0]) / (4.0 * ds * dv);

    return { price, delta, vega, vanna, volga };
}

// Analytical Reiner-Rubinstein Up-and-Out Call (H > S, K < H) or Down-and-Out Put (H < S, K > H)
fn double bs_ko_vanilla_price(double spot, double strike, double barrier, double rd, double rf, double t, double sigma, bool is_up_out_call)
{
    double df_d = exp_p(-rd * t);
    double df_f = exp_p(-rf * t);
    double s2 = sigma * sigma;
    double sqrt_t = sqrt_p(t);
    double sig_st = sigma * sqrt_t;
    double mu = (rd - rf - 0.5 * s2) / s2;

    if (is_up_out_call)
    {
        if (spot >= barrier || strike >= barrier) return 0.0;
        double x1 = ln_p(spot / strike) / sig_st + (mu + 1.0) * sig_st;
        double x2 = ln_p(spot / barrier) / sig_st + (mu + 1.0) * sig_st;
        double y1 = ln_p((barrier * barrier) / (spot * strike)) / sig_st + (mu + 1.0) * sig_st;
        double y2 = ln_p(barrier / spot) / sig_st + (mu + 1.0) * sig_st;

        double c_a = spot * df_f * norm_cdf(x1) - strike * df_d * norm_cdf(x1 - sig_st);
        double c_b = spot * df_f * norm_cdf(x2) - strike * df_d * norm_cdf(x2 - sig_st);
        double rp1 = pow_p(barrier / spot, 2.0 * (mu + 1.0));
        double rp0 = pow_p(barrier / spot, 2.0 * mu);
        double c_c = spot * df_f * rp1 * (norm_cdf(-y1) - norm_cdf(-y2))
                   - strike * df_d * rp0 * (norm_cdf(-y1 + sig_st) - norm_cdf(-y2 + sig_st));
        double val = c_a - c_b - c_c;
        return val > 0.0 ? val : 0.0;
    }
    else
    {
        if (spot <= barrier || strike <= barrier) return 0.0;
        double x1 = ln_p(spot / strike) / sig_st + (mu + 1.0) * sig_st;
        double x2 = ln_p(spot / barrier) / sig_st + (mu + 1.0) * sig_st;
        double y1 = ln_p((barrier * barrier) / (spot * strike)) / sig_st + (mu + 1.0) * sig_st;
        double y2 = ln_p(barrier / spot) / sig_st + (mu + 1.0) * sig_st;

        double p_a = strike * df_d * norm_cdf(-x1 + sig_st) - spot * df_f * norm_cdf(-x1);
        double p_b = strike * df_d * norm_cdf(-x2 + sig_st) - spot * df_f * norm_cdf(-x2);
        double rp1 = pow_p(barrier / spot, 2.0 * (mu + 1.0));
        double rp0 = pow_p(barrier / spot, 2.0 * mu);
        double p_c = strike * df_d * rp0 * (norm_cdf(y1 - sig_st) - norm_cdf(y2 - sig_st))
                   - spot * df_f * rp1 * (norm_cdf(y1) - norm_cdf(y2));
        double val = p_a - p_b - p_c;
        return val > 0.0 ? val : 0.0;
    }
}

fn GkGreeks bs_ko_vanilla_greeks(double spot, double strike, double barrier, double rd, double rf, double t, double sigma, bool is_up_out_call)
{
    double price = bs_ko_vanilla_price(spot, strike, barrier, rd, rf, t, sigma, is_up_out_call);
    double ds = spot * 1e-4;
    double dv = 1e-4;

    double[3] sp = { spot - ds, spot, spot + ds };
    double[3] sg = { sigma - dv, sigma, sigma + dv };
    double[3][3] p;
    for (int i = 0; i < 3; i++)
    {
        for (int j = 0; j < 3; j++)
        {
            p[i][j] = bs_ko_vanilla_price(sp[i], strike, barrier, rd, rf, t, sg[j], is_up_out_call);
        }
    }
    double delta = (p[2][1] - p[0][1]) / (2.0 * ds);
    double vega = (p[1][2] - p[1][0]) / (2.0 * dv);
    double volga = (p[1][2] - 2.0 * p[1][1] + p[1][0]) / (dv * dv);
    double vanna = (p[2][2] - p[2][0] - p[0][2] + p[0][0]) / (4.0 * ds * dv);
    return { price, delta, vega, vanna, volga };
}
