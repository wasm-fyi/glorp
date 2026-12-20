module fft;

import math_det;

@nogc nothrow:

// In-place iterative Cooley-Tukey radix-2 complex DFT:
// X[k] = sum_{n=0}^{N-1} x[n] * exp(-i * 2*pi*k*n/N)
void fftComplex(double* re, double* im, uint n) {
    // Bit-reversal permutation
    uint j = 0;
    for (uint i = 1; i < n; i++) {
        uint bit = n >> 1;
        while ((j & bit) != 0) {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if (i < j) {
            double tr = re[i]; re[i] = re[j]; re[j] = tr;
            double ti = im[i]; im[i] = im[j]; im[j] = ti;
        }
    }

    for (uint len = 2; len <= n; len <<= 1) {
        uint half = len >> 1;
        double ang = -TWO_PI / cast(double)len;
        double wStepRe = detCos(ang);
        double wStepIm = detSin(ang);

        for (uint start = 0; start < n; start += len) {
            double wRe = 1.0;
            double wIm = 0.0;
            for (uint k = 0; k < half; k++) {
                uint i0 = start + k;
                uint i1 = i0 + half;
                double tr = wRe * re[i1] - wIm * im[i1];
                double ti = wRe * im[i1] + wIm * re[i1];
                re[i1] = re[i0] - tr;
                im[i1] = im[i0] - ti;
                re[i0] += tr;
                im[i0] += ti;

                double nextRe = wRe * wStepRe - wIm * wStepIm;
                wIm = wRe * wStepIm + wIm * wStepRe;
                wRe = nextRe;
            }
        }
    }
}
