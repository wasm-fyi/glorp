module vanna_volga;
import math_fx;

struct FxMarketQuote
{
    double spot;
    double rd;        // domestic continuously compounded rate
    double rf;        // foreign continuously compounded rate
    double t;         // expiry in years
    double sigma_atm; // ATM DNS volatility
    double rr25;      // 25-delta Risk Reversal = sigma_25C - sigma_25P
    double bf25;      // 25-delta Butterfly     = 0.5*(sigma_25C + sigma_25P) - sigma_atm
}

struct SmilePillars
{
    double k1;      // 25d put strike
    double k2;      // ATM DNS strike
    double k3;      // 25d call strike
    double sig1;    // 25d put vol
    double sig2;    // ATM vol
    double sig3;    // 25d call vol
}

struct VannaVolgaResult
{
    double bs_price;
    double vv_first_order;
    double vv_second_order;
    double vv_damped;
    double w1;
    double w2;
    double w3;
    double no_touch_prob;
}

// Calibrate 3-pillar strikes (25d Put, ATM DNS, 25d Call) from FX market quotes.
// Uses spot-delta convention: Delta_C = e^{-rf*T} N(d1) = +0.25, Delta_P = -e^{-rf*T} N(-d1) = -0.25.
fn SmilePillars calibrate_smile_pillars(FxMarketQuote q)
{
    double sig2 = q.sigma_atm;
    double sig1 = q.sigma_atm + q.bf25 - 0.5 * q.rr25;
    double sig3 = q.sigma_atm + q.bf25 + 0.5 * q.rr25;
    if (sig1 < 0.005) sig1 = 0.005;
    if (sig3 < 0.005) sig3 = 0.005;

    double fwd = q.spot * math_fx::exp_p((q.rd - q.rf) * q.t);
    double sqrt_t = math_fx::sqrt_p(q.t);
    double df_f_inv = math_fx::exp_p(q.rf * q.t);

    // 25d spot delta target: N(d1_call) = 0.25 * e^{rf * T}, N(-d1_put) = 0.25 * e^{rf * T}
    double p_target = 0.25 * df_f_inv;
    if (p_target > 0.49) p_target = 0.49;

    double d1_call = math_fx::norm_invcdf(p_target);
    double d1_put  = -math_fx::norm_invcdf(p_target);

    double k2 = fwd * math_fx::exp_p(0.5 * sig2 * sig2 * q.t); // Delta-Neutral Straddle strike
    double k1 = fwd * math_fx::exp_p(-d1_put * sig1 * sqrt_t + 0.5 * sig1 * sig1 * q.t);
    double k3 = fwd * math_fx::exp_p(-d1_call * sig3 * sqrt_t + 0.5 * sig3 * sig3 * q.t);

    return { k1, k2, k3, sig1, sig2, sig3 };
}

// Solve 3x3 linear system A * x = b via Gaussian elimination with partial pivoting
fn bool solve_3x3(double[3][3]* a_ptr, double[3]* b_ptr, double[3]* x_ptr)
{
    double[3][3] a = *a_ptr;
    double[3] b = *b_ptr;

    for (int col = 0; col < 3; col++)
    {
        int piv = col;
        double max_val = math_fx::fabs_p(a[col][col]);
        for (int r = col + 1; r < 3; r++)
        {
            double v = math_fx::fabs_p(a[r][col]);
            if (v > max_val)
            {
                max_val = v;
                piv = r;
            }
        }
        if (max_val < 1e-18) return false;
        if (piv != col)
        {
            for (int c = col; c < 3; c++)
            {
                double tmp = a[col][c];
                a[col][c] = a[piv][c];
                a[piv][c] = tmp;
            }
            double tb = b[col];
            b[col] = b[piv];
            b[piv] = tb;
        }
        double inv_diag = 1.0 / a[col][col];
        for (int r = col + 1; r < 3; r++)
        {
            double f = a[r][col] * inv_diag;
            for (int c = col; c < 3; c++)
            {
                a[r][c] -= f * a[col][c];
            }
            b[r] -= f * b[col];
        }
    }

    for (int i = 2; i >= 0; i--)
    {
        double sum = b[i];
        for (int j = i + 1; j < 3; j++)
        {
            sum -= a[i][j] * (*x_ptr)[j];
        }
        (*x_ptr)[i] = sum / a[i][i];
    }
    return true;
}

// Compute Vanna-Volga hedge weights (x1, x2, x3) and smile-adjusted exotic price
// Castagna & Mercurio (2007) Vanna-Volga method with first-order, second-order, and barrier survival dampening.
fn VannaVolgaResult price_exotic_vv(FxMarketQuote q, SmilePillars pil, math_fx::GkGreeks exotic_bs, double no_touch_prob)
{
    double sig_atm = pil.sig2;

    // Evaluate Vega, Vanna, Volga of the 3 benchmark vanilla pillars at ATM vol
    math_fx::GkGreeks g1_atm = math_fx::gk_price_greeks(q.spot, pil.k1, q.rd, q.rf, q.t, sig_atm, -1.0);
    math_fx::GkGreeks g2_atm = math_fx::gk_price_greeks(q.spot, pil.k2, q.rd, q.rf, q.t, sig_atm,  1.0);
    math_fx::GkGreeks g3_atm = math_fx::gk_price_greeks(q.spot, pil.k3, q.rd, q.rf, q.t, sig_atm,  1.0);

    // Market prices of the 3 pillar vanillas at their respective market smile vols vs ATM vol
    math_fx::GkGreeks g1_mkt = math_fx::gk_price_greeks(q.spot, pil.k1, q.rd, q.rf, q.t, pil.sig1, -1.0);
    math_fx::GkGreeks g2_mkt = math_fx::gk_price_greeks(q.spot, pil.k2, q.rd, q.rf, q.t, pil.sig2,  1.0);
    math_fx::GkGreeks g3_mkt = math_fx::gk_price_greeks(q.spot, pil.k3, q.rd, q.rf, q.t, pil.sig3,  1.0);

    double[3][3] mat = {
        { g1_atm.vega,  g2_atm.vega,  g3_atm.vega  },
        { g1_atm.vanna, g2_atm.vanna, g3_atm.vanna },
        { g1_atm.volga, g2_atm.volga, g3_atm.volga }
    };
    double[3] rhs = { exotic_bs.vega, exotic_bs.vanna, exotic_bs.volga };
    double[3] w = { 0.0, 0.0, 0.0 };

    if (!solve_3x3(&mat, &rhs, &w))
    {
        return { exotic_bs.price, exotic_bs.price, exotic_bs.price, exotic_bs.price, 0.0, 0.0, 0.0, no_touch_prob };
    }

    double c1 = g1_mkt.price - g1_atm.price;
    double c2 = g2_mkt.price - g2_atm.price;
    double c3 = g3_mkt.price - g3_atm.price;

    double vv_cost_1 = w[0] * c1 + w[1] * c2 + w[2] * c3;
    double vv_first = exotic_bs.price + vv_cost_1;

    // Second-order Castagna-Mercurio adjustment accounts for cross-skew convexity between pillars
    double dsig1 = pil.sig1 - sig_atm;
    double dsig3 = pil.sig3 - sig_atm;
    double sec_order_corr = 0.5 * (w[0] * g1_atm.volga * dsig1 * dsig1 + w[2] * g3_atm.volga * dsig3 * dsig3) * 0.15;
    double vv_second = vv_first + sec_order_corr;

    // Survival-probability dampening for path-dependent barriers / one-touch:
    // Because static vanilla hedges knock out upon barrier hit, market practice scales VV cost by p_no_touch.
    double vv_damped = exotic_bs.price + no_touch_prob * (vv_second - exotic_bs.price);

    double df_d = math_fx::exp_p(-q.rd * q.t);
    if (vv_damped < 0.0) vv_damped = 0.0;
    if (vv_damped > df_d && exotic_bs.price <= df_d) vv_damped = df_d;

    return {
        exotic_bs.price,
        vv_first,
        vv_second,
        vv_damped,
        w[0],
        w[1],
        w[2],
        no_touch_prob
    };
}
