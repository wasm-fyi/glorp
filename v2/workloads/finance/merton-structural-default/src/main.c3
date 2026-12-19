module main;
import merton;

fn ulong splitmix64(ulong* state) @inline
{
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn long quantize(double x, double scale) @inline
{
    double s = x * scale;
    if (s > 9.0e17) s = 9.0e17;
    if (s < -9.0e17) s = -9.0e17;
    return (long)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

fn bool verify_kat()
{
    // Forward-to-inverse round-trip: known (V_A=150, sigma_A=0.25, D=100, r=0.04, T=1.0)
    double true_v = 150.0;
    double true_s = 0.25;
    double eq = 0.0;
    double sig_e = 0.0;
    merton::forward_merton(true_v, true_s, 100.0, 0.04, 1.0, &eq, &sig_e);

    MertonInput inp = {
        .equity = eq,
        .sigma_e = sig_e,
        .debt = 100.0,
        .r = 0.04,
        .mu_a = 0.08,
        .t = 1.0,
    };
    MertonResult r = merton::solve_merton_2d(inp);
    if (!r.converged) return false;
    if (merton::fabs_d(r.v_a - true_v) > 1.0e-6) return false;
    if (merton::fabs_d(r.sigma_a - true_s) > 1.0e-6) return false;
    if (r.dd_rn <= 1.0 || r.dd_rn >= 3.0) return false;
    if (r.pd_rn <= 0.01 || r.pd_rn >= 0.15) return false;

    // Higher leverage + higher asset vol must yield lower DD and higher credit spread
    MertonInput high_lev = {
        .equity = 15.0,
        .sigma_e = 1.25,
        .debt = 100.0,
        .r = 0.04,
        .mu_a = 0.08,
        .t = 1.0,
    };
    MertonResult r2 = merton::solve_merton_2d(high_lev);
    if (!r2.converged) return false;
    if (r2.dd_rn >= r.dd_rn || r2.spread_bps <= r.spread_bps) return false;
    return true;
}

fn ulong benchmark() @export("benchmark")
{
    if (!verify_kat()) return 0xDEAD0001;

    ulong rng = 0x4D4552544F4E3236;
    ulong h = 14695981039346656037;

    // Calibrate 256 corporate credit issuers across leverage & vol buckets
    for (int i = 0; i < 256; i++)
    {
        ulong r0 = splitmix64(&rng);
        ulong r1 = splitmix64(&rng);

        double debt = 50.0 + (double)(r0 % 950);
        double lev_ratio = 0.25 + (double)((r0 >> 12) % 240) * 0.01; // E/D in [0.25, 2.65]
        double equity = debt * lev_ratio;
        double sigma_e = 0.18 + (double)(r1 % 75) * 0.01; // 18% .. 92%
        double rf = 0.025 + (double)((r1 >> 10) % 35) * 0.001;
        double mu_a = rf + 0.03 + (double)((r1 >> 18) % 30) * 0.001;
        double horizon = 1.0 + (double)((r1 >> 26) % 4) * 0.5;

        MertonInput inp = {
            .equity = equity,
            .sigma_e = sigma_e,
            .debt = debt,
            .r = rf,
            .mu_a = mu_a,
            .t = horizon,
        };
        MertonResult res = merton::solve_merton_2d(inp);
        if (!res.converged) return 0xDEAD0002 + (ulong)i;

        h = fnv1a_u64(h, (ulong)quantize(res.v_a, 10000.0));
        h = fnv1a_u64(h, (ulong)quantize(res.sigma_a, 100000.0));
        h = fnv1a_u64(h, (ulong)quantize(res.dd_rn, 10000.0));
        h = fnv1a_u64(h, (ulong)quantize(res.dd_phys, 10000.0));
        h = fnv1a_u64(h, (ulong)quantize(res.pd_rn, 1000000.0));
        h = fnv1a_u64(h, (ulong)quantize(res.spread_bps, 100.0));
        h = fnv1a_u64(h, (ulong)res.iters);
    }

    return h;
}
