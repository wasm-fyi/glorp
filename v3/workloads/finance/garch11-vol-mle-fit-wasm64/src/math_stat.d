module math_stat;

extern(C) @nogc nothrow:

pragma(LDC_intrinsic, "llvm.sqrt.f64")
double llvmSqrt(double x);

pragma(LDC_intrinsic, "llvm.fabs.f64")
double llvmFabs(double x);

pragma(LDC_intrinsic, "llvm.log.f64")
double llvmLog(double x);

pragma(LDC_intrinsic, "llvm.exp.f64")
double llvmExp(double x);

enum double PI = 3.14159265358979323846;
enum double LOG_2PI = 1.83787706640934548356;
enum double SQRT_2_OVER_PI = 0.79788456080286535588;

double safeExp(double x) {
    if (x < -700.0) return 0.0;
    if (x > 700.0) return 1e304;
    return llvmExp(x);
}

double safeLog(double x) {
    if (x <= 1e-300) return -690.7755278982137;
    return llvmLog(x);
}

double tanhD(double x) {
    if (x > 20.0) return 1.0;
    if (x < -20.0) return -1.0;
    double e2 = safeExp(2.0 * x);
    return (e2 - 1.0) / (e2 + 1.0);
}

// Lanczos approximation for ln(Gamma(z)) for z > 0.5
double lgammaD(double z) {
    static immutable double[9] p = [
        0.99999999999980993,
        676.5203681218851,
       -1259.1392167224028,
        771.32342877765313,
       -176.61502916214059,
        12.507343278686905,
       -0.13857109526572012,
        9.9843695780195716e-6,
        1.5056327351493116e-7
    ];
    double x = z;
    if (x < 0.5) {
        // Reflection formula not needed for nu > 2, but keep safe
        return 0.0;
    }
    x -= 1.0;
    double a = p[0];
    double t = x + 7.5;
    for (int i = 1; i < 9; i++) {
        a += p[i] / (x + cast(double)i);
    }
    return 0.91893853320467274178 + (x + 0.5) * safeLog(t) - t + safeLog(a);
}

// Student-t log-likelihood constant: ln(Gamma((nu+1)/2)) - ln(Gamma(nu/2)) - 0.5*ln(pi*(nu-2))
double studentTConst(double nu) {
    return lgammaD(0.5 * (nu + 1.0)) - lgammaD(0.5 * nu) - 0.5 * safeLog(PI * (nu - 2.0));
}

// Deterministic Box-Muller standard normal generator from SplitMix64
ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15UL;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

double uniform01(ulong* state) {
    ulong r = splitmix64(state) >> 11;
    double u = cast(double)r * (1.0 / 9007199254740992.0);
    if (u < 1e-12) u = 1e-12;
    if (u > 1.0 - 1e-12) u = 1.0 - 1e-12;
    return u;
}

double stdNormal(ulong* state) {
    double u1 = uniform01(state);
    double u2 = uniform01(state);
    double r = llvmSqrt(-2.0 * safeLog(u1));
    // Pure cos via sin(x + pi/2)
    double theta = 2.0 * PI * u2;
    // Fast accurate cosine via glorp_math_fmt or Taylor
    double x = theta;
    if (x > PI) x -= 2.0 * PI;
    double sign = 1.0;
    if (x > 0.5 * PI) { x = PI - x; sign = -1.0; }
    else if (x < -0.5 * PI) { x = -PI - x; sign = -1.0; }
    double x2 = x * x;
    double c = sign * (1.0 + x2 * (-0.5 + x2 * (1.0 / 24.0 + x2 * (-1.0 / 720.0 + x2 * (1.0 / 40320.0 - x2 / 3628800.0)))));
    return r * c;
}
