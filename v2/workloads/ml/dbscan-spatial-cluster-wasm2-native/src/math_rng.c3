module math_rng;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;
const double LN2 = 0.69314718055994530942;

struct SplitMix64 {
    ulong state;
}

fn ulong SplitMix64.next_u64(&self) {
    self.state += 0x9e3779b97f4a7c15;
    ulong z = self.state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn double SplitMix64.next_uniform(&self) {
    ulong u = self.next_u64() >> 11;
    return ((double)u + 0.5) * (1.0 / 9007199254740992.0);
}

fn double dabs(double x) {
    return x < 0.0 ? -x : x;
}

fn double dsqrt(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 14; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn double dlog(double x) {
    if (x <= 1e-18) return -41.4;
    int exp2 = 0;
    double m = x;
    while (m >= 2.0) { m *= 0.5; exp2++; }
    while (m < 1.0) { m *= 2.0; exp2--; }
    // atanh series: log(m) = 2 * sum_{k=0..9} y^(2k+1) / (2k+1), y = (m-1)/(m+1)
    double y = (m - 1.0) / (m + 1.0);
    double y2 = y * y;
    double term = y;
    double sum = y;
    for (int k = 1; k <= 9; k++) {
        term *= y2;
        sum += term / (double)(2 * k + 1);
    }
    return 2.0 * sum + (double)exp2 * LN2;
}

fn double reduce_pi(double x) {
    long k = (long)(x / TWO_PI);
    double r = x - (double)k * TWO_PI;
    while (r > PI) r -= TWO_PI;
    while (r < -PI) r += TWO_PI;
    return r;
}

fn double dsin(double x) {
    double r = reduce_pi(x);
    if (r > HALF_PI) { r = PI - r; }
    else if (r < -HALF_PI) { r = -PI - r; }
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int k = 1; k <= 9; k++) {
        term *= -r2 / (double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

fn double dcos(double x) {
    return dsin(x + HALF_PI);
}

fn double SplitMix64.next_normal(&self) {
    double u1 = self.next_uniform();
    if (u1 < 1e-12) u1 = 1e-12;
    double u2 = self.next_uniform();
    return dsqrt(-2.0 * dlog(u1)) * dcos(TWO_PI * u2);
}

fn ulong fnv1a64_u32(ulong h, uint v) {
    for (uint s = 0; s < 32; s += 8) {
        h ^= (ulong)((v >> s) & 0xFF);
        h *= 1099511628211;
    }
    return h;
}
