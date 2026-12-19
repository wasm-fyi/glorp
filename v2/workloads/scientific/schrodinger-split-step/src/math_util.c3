module math_util;

const double PI = 3.1415926535897932384626433832795;
const double TWO_PI = 6.283185307179586476925286766559;
const double HALF_PI = 1.5707963267948966192313216916398;
const double LN2 = 0.69314718055994530941723212145818;

union DoubleBits {
    double f;
    ulong u;
}

fn double fabs_d(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double sqrt_d(double x) {
    if (x <= 0.0) return 0.0;
    DoubleBits db;
    db.f = x;
    db.u = (db.u >> 1) + 0x1FF8000000000000UL;
    double y = db.f;
    for (int i = 0; i < 6; i++) {
        y = 0.5 * (y + x / y);
    }
    return y;
}

fn double reduce_pi(double x) {
    double k = (double)(long)(x / TWO_PI);
    x -= k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    return x;
}

fn double sin_d(double x) {
    x = reduce_pi(x);
    if (x > HALF_PI) {
        x = PI - x;
    } else if (x < -HALF_PI) {
        x = -PI - x;
    }
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k <= 10; k++) {
        term *= -x2 / (double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

fn double cos_d(double x) {
    return sin_d(x + HALF_PI);
}

fn double exp_d(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) x = 700.0;
    long k = (long)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - (double)k * LN2;
    double sum = 1.0;
    double term = 1.0;
    for (int n = 1; n <= 14; n++) {
        term *= r / (double)n;
        sum += term;
    }
    if (k == 0) return sum;
    DoubleBits scale;
    long exp_bits = k + 1023;
    if (exp_bits <= 0) return 0.0;
    if (exp_bits >= 2047) return sum * 1e300;
    scale.u = ((ulong)exp_bits) << 52;
    return sum * scale.f;
}

fn ulong fnv1a_init() @inline {
    return 14695981039346656037UL;
}

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

fn ulong fnv1a_quant(ulong h, double v, double scale) {
    double scaled = v * scale;
    long q = (long)(scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5);
    return fnv1a_u64(h, (ulong)q);
}
