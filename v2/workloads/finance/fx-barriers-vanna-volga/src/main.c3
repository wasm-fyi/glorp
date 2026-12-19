module main;
import math_fx;
import vanna_volga;

fn ulong fnv64(ulong h, ulong v) @inline
{
    return (h ^ v) * 1099511628211UL;
}

// Saturating float->int quantization exercises Wasm 2.0 nontrapping-fptoint
fn long quantize_sat(double x, double scale) @inline
{
    double v = x * scale;
    if (v > 9.0e18) v = 9.0e18;
    if (v < -9.0e18) v = -9.0e18;
    return (long)v;
}

fn bool verify_kat()
{
    // 1. Garman-Kohlhagen Put-Call Parity: C - P = S*e^{-rf*T} - K*e^{-rd*T}
    double spot = 1.0850;
    double strike = 1.1000;
    double rd = 0.045;
    double rf = 0.032;
    double t = 0.75;
    double sig = 0.082;
    math_fx::GkGreeks c = math_fx::gk_price_greeks(spot, strike, rd, rf, t, sig,  1.0);
    math_fx::GkGreeks p = math_fx::gk_price_greeks(spot, strike, rd, rf, t, sig, -1.0);
    double rhs = spot * math_fx::exp_p(-rf * t) - strike * math_fx::exp_p(-rd * t);
    if (math_fx::fabs_p((c.price - p.price) - rhs) > 1e-8) return false;

    // 2. 25-delta pillar calibration check
    FxMarketQuote q = { spot, rd, rf, t, sig, -0.0085, 0.0030 };
    SmilePillars pil = vanna_volga::calibrate_smile_pillars(q);
    math_fx::GkGreeks p25 = math_fx::gk_price_greeks(spot, pil.k1, rd, rf, t, pil.sig1, -1.0);
    math_fx::GkGreeks c25 = math_fx::gk_price_greeks(spot, pil.k3, rd, rf, t, pil.sig3,  1.0);
    if (math_fx::fabs_p(p25.delta + 0.25) > 1e-6) return false;
    if (math_fx::fabs_p(c25.delta - 0.25) > 1e-6) return false;

    // 3. Zero-smile consistency: if RR25 == 0 and BF25 == 0, VV price == BS price
    FxMarketQuote q_flat = { spot, rd, rf, t, sig, 0.0, 0.0 };
    SmilePillars pil_flat = vanna_volga::calibrate_smile_pillars(q_flat);
    math_fx::GkGreeks ot_up = math_fx::bs_onetouch_greeks(spot, 1.1400, rd, rf, t, sig, true);
    VannaVolgaResult vv_flat = vanna_volga::price_exotic_vv(q_flat, pil_flat, ot_up, 1.0 - ot_up.price * math_fx::exp_p(rd * t));
    if (math_fx::fabs_p(vv_flat.vv_damped - ot_up.price) > 1e-9) return false;

    // 4. One-Touch + No-Touch = DF_d identity & barrier ordering
    double ot_down = math_fx::bs_onetouch_greeks(spot, 1.0300, rd, rf, t, sig, false).price;
    double df_d = math_fx::exp_p(-rd * t);
    if (ot_down <= 0.0 || ot_down >= df_d) return false;

    // 5. Knock-out barrier price < corresponding vanilla price
    double uo_call = math_fx::bs_ko_vanilla_greeks(spot, 1.0900, 1.1600, rd, rf, t, sig, true).price;
    double van_call = math_fx::gk_price_greeks(spot, 1.0900, rd, rf, t, sig, 1.0).price;
    if (uo_call <= 0.0 || uo_call >= van_call) return false;

    return true;
}

fn ulong benchmark() @export("benchmark")
{
    if (!verify_kat()) return 0xDEAD0001UL;

    // 4 realistic FX regimes: EURUSD, USDJPY, GBPUSD, AUDUSD
    double[4] spots   = { 1.0850, 151.40, 1.2680, 0.6540 };
    double[4] rds     = { 0.0480, 0.0025, 0.0500, 0.0435 };
    double[4] rfs     = { 0.0325, 0.0480, 0.0480, 0.0480 };
    double[4] vols    = { 0.0740, 0.1020, 0.0810, 0.0960 };
    double[4] rrs     = { -0.0095, -0.0165, -0.0110, -0.0140 };
    double[4] bfs     = { 0.0028, 0.0042, 0.0031, 0.0038 };

    double[6] tenors = { 0.083333, 0.25, 0.50, 1.0, 1.5, 2.0 };

    ulong h = 14695981039346656037UL;

    for (int pair = 0; pair < 4; pair++)
    {
        for (int ti = 0; ti < 6; ti++)
        {
            double t = tenors[ti];
            double vol = vols[pair] * (1.0 + 0.04 * (double)ti);
            FxMarketQuote q = { spots[pair], rds[pair], rfs[pair], t, vol, rrs[pair], bfs[pair] };
            SmilePillars pil = vanna_volga::calibrate_smile_pillars(q);

            h = fnv64(h, (ulong)quantize_sat(pil.k1, 1e6));
            h = fnv64(h, (ulong)quantize_sat(pil.k2, 1e6));
            h = fnv64(h, (ulong)quantize_sat(pil.k3, 1e6));

            double df_d_inv = math_fx::exp_p(q.rd * t);

            // Sweep 4 One-Touch barriers (2 up, 2 down) + 4 Knock-Out barrier vanillas (2 UO-call, 2 DO-put)
            for (int b = 0; b < 4; b++)
            {
                bool up = (b < 2);
                double mult = up ? (1.035 + 0.03 * (double)b) : (0.965 - 0.03 * (double)(b - 2));
                double barrier = spots[pair] * mult;

                math_fx::GkGreeks ot = math_fx::bs_onetouch_greeks(q.spot, barrier, q.rd, q.rf, q.t, q.sigma_atm, up);
                double p_no_touch = math_fx::fmax_p(0.0, 1.0 - ot.price * df_d_inv);
                VannaVolgaResult res_ot = vanna_volga::price_exotic_vv(q, pil, ot, p_no_touch);

                h = fnv64(h, (ulong)quantize_sat(res_ot.bs_price, 1e8));
                h = fnv64(h, (ulong)quantize_sat(res_ot.vv_first_order, 1e8));
                h = fnv64(h, (ulong)quantize_sat(res_ot.vv_damped, 1e8));
                h = fnv64(h, (ulong)quantize_sat(res_ot.w1 + res_ot.w2 + res_ot.w3, 1e6));

                // Knock-out vanilla aligned with same barrier
                double strike = up ? (spots[pair] * (0.995 + 0.01 * (double)b)) : (spots[pair] * (1.005 - 0.01 * (double)(b - 2)));
                math_fx::GkGreeks ko = math_fx::bs_ko_vanilla_greeks(q.spot, strike, barrier, q.rd, q.rf, q.t, q.sigma_atm, up);
                VannaVolgaResult res_ko = vanna_volga::price_exotic_vv(q, pil, ko, p_no_touch);

                h = fnv64(h, (ulong)quantize_sat(res_ko.bs_price, 1e8));
                h = fnv64(h, (ulong)quantize_sat(res_ko.vv_second_order, 1e8));
                h = fnv64(h, (ulong)quantize_sat(res_ko.vv_damped, 1e8));
            }
        }
    }

    return h;
}
