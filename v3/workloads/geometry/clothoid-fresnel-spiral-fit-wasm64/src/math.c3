module cmath;

const double PI      = 3.14159265358979323846;
const double TWO_PI  = 6.28318530717958647693;
const double HALF_PI = 1.57079632679489661923;
const double INV_TWO_PI = 0.15915494309189533577;

fn double fabs(double x) {
    return x < 0.0 ? -x : x;
}

fn double fmin(double a, double b) {
    return a < b ? a : b;
}

fn double fmax(double a, double b) {
    return a > b ? a : b;
}

fn double clamp(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

union F64Bits {
    double d;
    ulong u;
}

// IEEE-754 double square root via bit-seeded Newton-Raphson (converges to < 1e-16 in 5 steps).
fn double sqrt(double x) {
    if (x <= 0.0) return 0.0;
    F64Bits b;
    b.d = x;
    b.u = (b.u >> 1) + 0x1ff8000000000000;
    double y = b.d;
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    y = 0.5 * (y + x / y);
    return y;
}

fn double norm_angle(double a) {
    long k = (long)(a * INV_TWO_PI + (a >= 0.0 ? 0.5 : -0.5));
    double r = a - (double)k * TWO_PI;
    if (r > PI) r -= TWO_PI;
    if (r < -PI) r += TWO_PI;
    return r;
}

// Computes sin(x) and cos(x) using quadrant reduction + degree-13 Taylor/Horner polynomials.
fn void sincos(double x, double* out_s, double* out_c) {
    // Reduce x to [-PI, PI] using Payne-Hanek-style split PI constants
    double kf = x * INV_TWO_PI + (x >= 0.0 ? 0.5 : -0.5);
    long k = (long)kf;
    double kd = (double)k;
    // High/low split of TWO_PI for accurate argument reduction
    const double TP_HI = 6.28318530717958623200;
    const double TP_LO = 2.44929359829470635445e-16;
    double r = (x - kd * TP_HI) - kd * TP_LO;

    // Reduce to [-PI/4, PI/4] quadrant q in {0,1,2,3}
    double qf = r * (2.0 / PI) + (r >= 0.0 ? 0.5 : -0.5);
    int q = (int)qf;
    const double HP_HI = 1.57079632679489655800;
    const double HP_LO = 6.12323399573676588613e-17;
    double u = (r - (double)q * HP_HI) - (double)q * HP_LO;
    double u2 = u * u;

    // sin(u) on [-PI/4, PI/4]
    double su = u * (1.0 + u2 * (-1.66666666666666657415e-1
                    + u2 * ( 8.33333333333333321769e-3
                    + u2 * (-1.98412698412698412698e-4
                    + u2 * ( 2.75573192239858906526e-6
                    + u2 * (-2.50521083854417187751e-8
                    + u2 *   1.60590438368216145994e-10))))));

    // cos(u) on [-PI/4, PI/4]
    double cu = 1.0 + u2 * (-0.5
                    + u2 * ( 4.16666666666666643537e-2
                    + u2 * (-1.38888888888888894189e-3
                    + u2 * ( 2.48015873015873015873e-5
                    + u2 * (-2.75573192239858906526e-7
                    + u2 * ( 2.08767569878680989792e-9
                    + u2 *  (-1.14707455977297247139e-11)))))));

    int m = q & 3;
    if (m == 0) {
        *out_s = su;
        *out_c = cu;
    } else if (m == 1) {
        *out_s = cu;
        *out_c = -su;
    } else if (m == 2) {
        *out_s = -su;
        *out_c = -cu;
    } else {
        *out_s = -cu;
        *out_c = su;
    }
}

fn double sin(double x) {
    double s;
    double c;
    sincos(x, &s, &c);
    return s;
}

fn double cos(double x) {
    double s;
    double c;
    sincos(x, &s, &c);
    return c;
}

// Accurate atan(x) for x in [0, 1] using range reduction around tan(pi/12) + Taylor series.
fn double atan_unit(double x) {
    // Reduce to |t| <= tan(pi/12) ~= 0.267949
    const double TAN_PI_12 = 0.26794919243112270647;
    const double TAN_PI_6  = 0.57735026918962576451;
    const double PI_6      = 0.52359877559829887308;
    double base = 0.0;
    double t = x;
    if (x > TAN_PI_12) {
        base = PI_6;
        t = (x - TAN_PI_6) / (1.0 + x * TAN_PI_6);
    }
    double t2 = t * t;
    double p = t * (1.0 + t2 * (-1.0 / 3.0
                    + t2 * ( 1.0 / 5.0
                    + t2 * (-1.0 / 7.0
                    + t2 * ( 1.0 / 9.0
                    + t2 * (-1.0 / 11.0
                    + t2 * ( 1.0 / 13.0
                    + t2 * (-1.0 / 15.0
                    + t2 * ( 1.0 / 17.0
                    + t2 * (-1.0 / 19.0))))))))));
    return base + p;
}

fn double atan2(double y, double x) {
    if (x == 0.0 && y == 0.0) return 0.0;
    double ax = fabs(x);
    double ay = fabs(y);
    double a;
    if (ax >= ay) {
        a = atan_unit(ay / ax);
    } else {
        a = HALF_PI - atan_unit(ax / ay);
    }
    if (x < 0.0) a = PI - a;
    if (y < 0.0) a = -a;
    return a;
}

fn void* memcpy(void* dst, void* src, usz n) @export("memcpy") {
    char* d = (char*)dst;
    char* s = (char*)src;
    for (usz i = 0; i < n; i++) {
        d[i] = s[i];
    }
    return dst;
}

fn void* memset(void* dst, int val, usz n) @export("memset") {
    char* d = (char*)dst;
    char c = (char)val;
    for (usz i = 0; i < n; i++) {
        d[i] = c;
    }
    return dst;
}
