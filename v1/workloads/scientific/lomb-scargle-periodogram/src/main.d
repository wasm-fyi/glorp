module main;

import math_det;
import lomb_scargle;

extern(C) @nogc nothrow:

ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

double randUniform(ref ulong rng) {
    ulong r = splitmix64(rng) >> 11;
    return cast(double)r * (1.0 / 9007199254740992.0);
}

// Generate unevenly sampled astrophysical light curve with observation gaps,
// multi-harmonic Cepheid/binary signal, and red + white noise
void generateLightCurve(
    double* t,
    double* y,
    uint n,
    double spanDays,
    double f1,
    double f2,
    ref ulong rng
) {
    double cur = 0.0;
    double dtAvg = spanDays / cast(double)n;
    double redNoise = 0.0;
    for (uint i = 0; i < n; i++) {
        // Irregular nightly cadence + occasional multi-day weather/solar gaps
        double step = dtAvg * (0.25 + 1.5 * randUniform(rng));
        if ((i % 37) == 19) step += 3.5 * dtAvg;
        cur += step;
        t[i] = cur;

        double u1 = randUniform(rng) + 1e-12;
        double u2 = randUniform(rng);
        double gauss = detSqrt(-2.0 * detLog(u1)) * detCos(TWO_PI * u2);
        redNoise = 0.65 * redNoise + 0.12 * gauss;

        double sig = 1.35 * detSin(TWO_PI * f1 * cur + 0.4)
                   + 0.45 * detSin(TWO_PI * 2.0 * f1 * cur + 1.1)
                   + 0.85 * detCos(TWO_PI * f2 * cur - 0.7);
        y[i] = sig + redNoise + 0.25 * gauss;
    }
}

__gshared double[MAX_SAMPLES] g_t = 0;
__gshared double[MAX_SAMPLES] g_y = 0;
__gshared double[MAX_OUT_FREQS] g_freqs = 0;
__gshared double[MAX_OUT_FREQS] g_pFast = 0;
__gshared double[MAX_OUT_FREQS] g_pDirect = 0;

ulong benchmark() {
    ulong h = fnv1aInit();
    ulong rng = 0x243F6A8885A308D3UL;

    // 1. Cross-validate Fast Press-Rybicki O(N log N) vs Direct O(N^2) on N=128 uneven samples
    uint nVal = 128;
    generateLightCurve(g_t.ptr, g_y.ptr, nVal, 60.0, 0.31, 0.73, rng);
    uint noutVal = fastLombScargle(g_t.ptr, g_y.ptr, nVal, 4.0, 1.0, g_freqs.ptr, g_pFast.ptr);
    if (noutVal == 0) return 0xDEAD0001UL;

    directLombScargle(g_t.ptr, g_y.ptr, nVal, g_freqs.ptr, noutVal, g_pDirect.ptr);
    double maxRelErr = 0.0;
    for (uint k = 0; k < noutVal; k++) {
        double err = detFabs(g_pFast[k] - g_pDirect[k]);
        double denom = g_pDirect[k] > 1.0 ? g_pDirect[k] : 1.0;
        double rel = err / denom;
        if (rel > maxRelErr) maxRelErr = rel;
        h = fnv1aMixDouble(h, g_pFast[k]);
    }
    if (maxRelErr > 5e-3) return 0xDEAD0002UL;

    // 2. Large astrophysical light curves (N=512 and N=768) with strong multi-periodic signals
    uint[2] sizes = [512, 768];
    double[2] spans = [180.0, 260.0];
    double[2] trueF1 = [0.285, 0.412];
    double[2] trueF2 = [0.640, 0.195];

    for (uint sc = 0; sc < 2; sc++) {
        uint n = sizes[sc];
        generateLightCurve(g_t.ptr, g_y.ptr, n, spans[sc], trueF1[sc], trueF2[sc], rng);
        uint nout = fastLombScargle(g_t.ptr, g_y.ptr, n, 4.0, 1.0, g_freqs.ptr, g_pFast.ptr);
        if (nout == 0) return 0xDEAD0010UL | cast(ulong)sc;

        PeriodogramPeak pk = findTopPeak(g_freqs.ptr, g_pFast.ptr, nout, n);
        if (detFabs(pk.freq - trueF1[sc]) > 0.02) return 0xDEAD0020UL | cast(ulong)sc;
        if (pk.power < 40.0 || pk.fap > 1e-6) return 0xDEAD0030UL | cast(ulong)sc;

        h = fnv1aMixDouble(h, pk.freq);
        h = fnv1aMixDouble(h, pk.power);
        h = fnv1aMixDouble(h, pk.fap);
        for (uint k = 0; k < nout; k += 4) {
            h = fnv1aMixDouble(h, g_pFast[k]);
        }
    }

    return h;
}
