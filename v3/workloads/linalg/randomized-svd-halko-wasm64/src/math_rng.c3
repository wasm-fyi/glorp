module math_rng;

fn double abs_d(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double sqrt_d(double x) @inline {
    if (x <= 0.0) return 0.0;
    return $$sqrt(x);
}

// Pure IEEE-754 ln(x) for x > 0 via binary reduction to [sqrt(0.5), sqrt(2)] and atanh series.
fn double ln_d(double x) {
    if (x <= 0.0) return -1.0e300;
    const double SQRT2 = 1.4142135623730950488;
    const double SQRT_HALF = 0.70710678118654752440;
    const double LN2 = 0.69314718055994530942;

    int k = 0;
    double m = x;
    while (m >= SQRT2) {
        m *= 0.5;
        k++;
    }
    while (m < SQRT_HALF) {
        m *= 2.0;
        k--;
    }
    double u = (m - 1.0) / (m + 1.0);
    double u2 = u * u;
    double term = u;
    double sum = 0.0;
    for (int n = 1; n <= 19; n += 2) {
        sum += term / (double)n;
        term *= u2;
    }
    return 2.0 * sum + (double)k * LN2;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn double rand_unit(ulong* state) {
    ulong u = splitmix64(state) >> 11;
    return (double)u * (1.0 / 9007199254740992.0);
}

fn double rand_signed(ulong* state) {
    return 2.0 * rand_unit(state) - 1.0;
}

// Marsaglia polar method for standard normal N(0, 1) variates.
fn double rand_normal(ulong* state) {
    while (true) {
        double u = rand_signed(state);
        double v = rand_signed(state);
        double s = u * u + v * v;
        if (s > 1.0e-12 && s < 1.0) {
            return u * sqrt_d(-2.0 * ln_d(s) / s);
        }
    }
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong quantize_hash(ulong h, double v, double scale) {
    double clean = (v == 0.0) ? 0.0 : v;
    double scaled = clean * scale;
    if (scaled > 9.0e15) scaled = 9.0e15;
    if (scaled < -9.0e15) scaled = -9.0e15;
    long q = (long)(scaled >= 0.0 ? (scaled + 0.5) : (scaled - 0.5));
    return fnv1a64_u64(h, (ulong)q);
}
