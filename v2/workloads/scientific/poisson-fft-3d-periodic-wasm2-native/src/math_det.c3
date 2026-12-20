module math_det;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;
const double LN2 = 0.693147180559945309417;
const double INV_LN2 = 1.44269504088896340736;

fn double fabs(double x) @inline {
    return x < 0.0 ? -x : x;
}

fn double sqrt(double x) {
    if (x <= 0.0) return 0.0;
    ulong bits = *(ulong*)(&x);
    long exp_b = (long)((bits >> 52) & 0x7FF) - 1023;
    long half_e = (exp_b >> 1) + 1023;
    ulong init_bits = ((ulong)half_e << 52) | (bits & 0x000FFFFFFFFFFFFF);
    double y = *(double*)(&init_bits);
    for (int i = 0; i < 6; i++) {
        y = 0.5 * (y + x / y);
    }
    return y;
}

fn double sin(double x) {
    double kf = x / TWO_PI;
    long k = kf >= 0.0 ? (long)(kf + 0.5) : (long)(kf - 0.5);
    double r = x - (double)k * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;
    if (r > HALF_PI) {
        r = PI - r;
    } else if (r < -HALF_PI) {
        r = -PI - r;
    }
    double r2 = r * r;
    double poly = 1.0 + r2 * (-1.0 / 6.0 + r2 * (1.0 / 120.0 + r2 * (-1.0 / 5040.0
        + r2 * (1.0 / 362880.0 + r2 * (-1.0 / 39916800.0 + r2 * (1.0 / 6227020800.0
        + r2 * (-1.0 / 1307674368000.0 + r2 * (1.0 / 355687428096000.0))))))));
    return r * poly;
}

fn double cos(double x) {
    return sin(x + HALF_PI);
}

fn double exp(double x) {
    if (x > 80.0) return 5.54062238439351e34;
    if (x < -80.0) return 0.0;
    double kf = x * INV_LN2;
    long k = kf >= 0.0 ? (long)(kf + 0.5) : (long)(kf - 0.5);
    double r = x - (double)k * LN2;
    double p = 1.0 / 39916800.0;
    p = p * r + 1.0 / 3628800.0;
    p = p * r + 1.0 / 362880.0;
    p = p * r + 1.0 / 40320.0;
    p = p * r + 1.0 / 5040.0;
    p = p * r + 1.0 / 720.0;
    p = p * r + 1.0 / 120.0;
    p = p * r + 1.0 / 24.0;
    p = p * r + 1.0 / 6.0;
    p = p * r + 0.5;
    p = p * r + 1.0;
    p = p * r + 1.0;
    ulong bits = ((ulong)(k + 1023)) << 52;
    double pow2k = *(double*)(&bits);
    return p * pow2k;
}

fn ulong fnv1a_init() @inline {
    return 14695981039346656037;
}

fn ulong fnv1a_mix_u64(ulong h, ulong v) @inline {
    for (int i = 0; i < 8; i++) {
        h ^= (v & 0xFF);
        h *= 1099511628211;
        v >>= 8;
    }
    return h;
}

fn ulong fnv1a_mix_f64(ulong h, double x) @inline {
    double clean = (x == 0.0) ? 0.0 : x;
    ulong bits = *(ulong*)(&clean);
    return fnv1a_mix_u64(h, bits);
}
