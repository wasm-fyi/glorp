module lomb_scargle;

import math_det;
import fft;

@nogc nothrow:

enum uint MAX_SAMPLES = 1024;
enum uint MAX_FFT = 16384;
enum uint MAX_OUT_FREQS = 2048;

// Global static work buffers (= 0 keeps them in .bss so 0 bytes in Wasm data segment)
__gshared double[MAX_FFT] g_yRe = 0;
__gshared double[MAX_FFT] g_yIm = 0;
__gshared double[MAX_FFT] g_wRe = 0;
__gshared double[MAX_FFT] g_wIm = 0;

struct PeriodogramPeak {
    double freq;
    double power;
    double fap;
}

// 4-point cubic Lagrange extirpolation onto cyclic DFT grid of size ndim
void spreadPoint(double y, double* arr, uint ndim, double x) {
    // Wrap x into [0, ndim)
    double nf = cast(double)ndim;
    long wraps = cast(long)(x / nf);
    x -= cast(double)wraps * nf;
    if (x < 0.0) x += nf;

    long ix = cast(long)x;
    double frac = x - cast(double)ix;
    if (detFabs(frac) < 1e-13) {
        uint idx = cast(uint)(ix % cast(long)ndim);
        arr[idx] += y;
        return;
    }

    // 4 grid nodes: j0, j0+1, j0+2, j0+3 with j0 = ix - 1
    // Local coordinate u = x - j0 in [1, 2)
    long j0 = ix - 1;
    double u = frac + 1.0;

    // Lagrange weights at nodes 0, 1, 2, 3 evaluated at u:
    // L0 = -(u-1)*(u-2)*(u-3) / 6
    // L1 =  u*(u-2)*(u-3) / 2
    // L2 = -u*(u-1)*(u-3) / 2
    // L3 =  u*(u-1)*(u-2) / 6
    double u0 = u;
    double u1 = u - 1.0;
    double u2 = u - 2.0;
    double u3 = u - 3.0;

    double[4] w = [
        -u1 * u2 * u3 / 6.0,
         u0 * u2 * u3 * 0.5,
        -u0 * u1 * u3 * 0.5,
         u0 * u1 * u2 / 6.0
    ];

    for (int r = 0; r < 4; r++) {
        long m = (j0 + r) % cast(long)ndim;
        if (m < 0) m += cast(long)ndim;
        arr[cast(uint)m] += y * w[r];
    }
}

// Fast O(N log N) Press-Rybicki Lomb-Scargle periodogram
// Computes power P[k] at frequencies f_k = (k+1) / (ofac * span) for k = 0 .. nout-1
uint fastLombScargle(
    const(double)* t,
    const(double)* y,
    uint n,
    double ofac,
    double hifac,
    double* outFreqs,
    double* outPower
) {
    if (n < 4 || n > MAX_SAMPLES) return 0;

    double tMin = t[0], tMax = t[0];
    double sumY = 0.0;
    for (uint i = 0; i < n; i++) {
        if (t[i] < tMin) tMin = t[i];
        if (t[i] > tMax) tMax = t[i];
        sumY += y[i];
    }
    double span = tMax - tMin;
    if (span <= 1e-12) return 0;

    double meanY = sumY / cast(double)n;
    double varY = 0.0;
    for (uint i = 0; i < n; i++) {
        double dy = y[i] - meanY;
        varY += dy * dy;
    }
    varY /= cast(double)(n - 1);
    if (varY <= 1e-30) return 0;

    uint nout = cast(uint)(0.5 * ofac * hifac * cast(double)n);
    if (nout > MAX_OUT_FREQS) nout = MAX_OUT_FREQS;
    if (nout == 0) return 0;

    // Choose power-of-2 FFT size >= 16 * nout for high-accuracy 4-point Lagrange extirpolation up to 2*omega
    uint need = nout * 16;
    uint ndim = 64;
    while (ndim < need && ndim < MAX_FFT) {
        ndim <<= 1;
    }
    if (ndim > MAX_FFT) ndim = MAX_FFT;
    if (2 * nout >= ndim / 2) return 0;

    for (uint i = 0; i < ndim; i++) {
        g_yRe[i] = 0.0;
        g_yIm[i] = 0.0;
        g_wRe[i] = 0.0;
        g_wIm[i] = 0.0;
    }

    double df = 1.0 / (ofac * span);
    double scale = cast(double)ndim * df;
    for (uint i = 0; i < n; i++) {
        double x = (t[i] - tMin) * scale;
        spreadPoint(y[i] - meanY, g_yRe.ptr, ndim, x);
        spreadPoint(1.0, g_wRe.ptr, ndim, x);
    }

    fftComplex(g_yRe.ptr, g_yIm.ptr, ndim);
    fftComplex(g_wRe.ptr, g_wIm.ptr, ndim);

    double nf = cast(double)n;
    double inv2Var = 1.0 / (2.0 * varY);

    for (uint k = 0; k < nout; k++) {
        uint bin = k + 1;
        uint bin2 = 2 * bin;
        outFreqs[k] = cast(double)bin * df;

        // DFT sum: Re = sum cos(w*dt), -Im = sum sin(w*dt)
        double cy = g_yRe[bin];
        double sy = -g_yIm[bin];
        double c2 = g_wRe[bin2];
        double s2 = -g_wIm[bin2];

        double twoOmegaTau = detAtan2(s2, c2);
        double omegaTau = 0.5 * twoOmegaTau;
        double cTau = detCos(omegaTau);
        double sTau = detSin(omegaTau);
        double c2Tau = detCos(twoOmegaTau);
        double s2Tau = detSin(twoOmegaTau);

        double yc = cy * cTau + sy * sTau;
        double ys = sy * cTau - cy * sTau;
        double cc = 0.5 * (nf + c2 * c2Tau + s2 * s2Tau);
        double ss = 0.5 * (nf - c2 * c2Tau - s2 * s2Tau);

        double p = 0.0;
        if (cc > 1e-12) p += (yc * yc) / cc;
        if (ss > 1e-12) p += (ys * ys) / ss;
        outPower[k] = p * inv2Var;
    }

    return nout;
}

// Direct O(N^2) Lomb-Scargle for cross-validation on small datasets
void directLombScargle(
    const(double)* t,
    const(double)* y,
    uint n,
    const(double)* freqs,
    uint nFreqs,
    double* outPower
) {
    double meanY = 0.0;
    for (uint i = 0; i < n; i++) meanY += y[i];
    meanY /= cast(double)n;

    double varY = 0.0;
    for (uint i = 0; i < n; i++) {
        double dy = y[i] - meanY;
        varY += dy * dy;
    }
    varY /= cast(double)(n - 1);
    double inv2Var = 1.0 / (2.0 * varY);

    for (uint k = 0; k < nFreqs; k++) {
        double w = TWO_PI * freqs[k];
        double s2 = 0.0, c2 = 0.0;
        for (uint i = 0; i < n; i++) {
            double wt2 = 2.0 * w * t[i];
            s2 += detSin(wt2);
            c2 += detCos(wt2);
        }
        double tau = 0.5 * detAtan2(s2, c2) / w;

        double yc = 0.0, ys = 0.0, cc = 0.0, ss = 0.0;
        for (uint i = 0; i < n; i++) {
            double ph = w * (t[i] - tau);
            double c = detCos(ph);
            double s = detSin(ph);
            double dy = y[i] - meanY;
            yc += dy * c;
            ys += dy * s;
            cc += c * c;
            ss += s * s;
        }
        double p = 0.0;
        if (cc > 1e-12) p += (yc * yc) / cc;
        if (ss > 1e-12) p += (ys * ys) / ss;
        outPower[k] = p * inv2Var;
    }
}

// Extract top spectral peak with parabolic interpolation and approximate FAP
PeriodogramPeak findTopPeak(const(double)* freqs, const(double)* power, uint nout, uint nSamples) {
    uint best = 0;
    for (uint k = 1; k < nout; k++) {
        if (power[k] > power[best]) best = k;
    }
    double fPeak = freqs[best];
    double pPeak = power[best];
    if (best > 0 && best + 1 < nout) {
        double p0 = power[best - 1];
        double p1 = power[best];
        double p2 = power[best + 1];
        double denom = p0 - 2.0 * p1 + p2;
        if (detFabs(denom) > 1e-12) {
            double delta = 0.5 * (p0 - p2) / denom;
            if (delta > -0.5 && delta < 0.5) {
                double df = freqs[1] - freqs[0];
                fPeak += delta * df;
                pPeak -= 0.25 * (p0 - p2) * delta;
            }
        }
    }
    // Scargle FAP approximation: 1 - (1 - exp(-z))^M_eff
    double ez = detExp(-pPeak);
    double mEff = cast(double)nout;
    double fap = (ez < 1e-5) ? (mEff * ez) : (1.0 - detExp(mEff * detLog(1.0 - ez)));
    return PeriodogramPeak(fPeak, pPeak, fap);
}
