module ifft;

import types;

extern (C) void rt_sincosf(float x, float* s_out, float* c_out);

private enum float PI = 3.14159265358979323846f;

void initIFFT(ref SynthWorkspace ws) {
    /* 11-bit reversal for FFT_SIZE = 2048 */
    for (size_t i = 0; i < FFT_SIZE; i++) {
        size_t x = i;
        size_t r = 0;
        for (int b = 0; b < 11; b++) {
            r = (r << 1) | (x & 1);
            x >>= 1;
        }
        ws.bitrev[i] = cast(ushort)r;
    }

    /* Inverse FFT twiddle factors: exp(+i * 2*pi * k / N) */
    for (size_t k = 0; k < HALF_FFT; k++) {
        float angle = (2.0f * PI * cast(float)k) / cast(float)FFT_SIZE;
        float s = 0.0f;
        float c = 0.0f;
        rt_sincosf(angle, &s, &c);
        ws.tw_cos[k] = c;
        ws.tw_sin[k] = s;
    }
}

/*
 * In-place 2048-point Cooley-Tukey radix-2 Inverse FFT with 1/N scaling.
 */
void runIFFT(ref SynthWorkspace ws) {
    for (size_t i = 0; i < FFT_SIZE; i++) {
        size_t j = ws.bitrev[i];
        if (i < j) {
            float tr = ws.spec_re[i];
            float ti = ws.spec_im[i];
            ws.spec_re[i] = ws.spec_re[j];
            ws.spec_im[i] = ws.spec_im[j];
            ws.spec_re[j] = tr;
            ws.spec_im[j] = ti;
        }
    }

    size_t half_step = 1;
    size_t tw_stride = HALF_FFT;
    while (half_step < FFT_SIZE) {
        size_t step = half_step << 1;
        for (size_t group = 0; group < FFT_SIZE; group += step) {
            size_t tw_idx = 0;
            for (size_t k = 0; k < half_step; k++) {
                size_t i0 = group + k;
                size_t i1 = i0 + half_step;
                float wr = ws.tw_cos[tw_idx];
                float wi = ws.tw_sin[tw_idx];

                float xr = ws.spec_re[i1];
                float xi = ws.spec_im[i1];
                float tr = xr * wr - xi * wi;
                float ti = xr * wi + xi * wr;

                float ur = ws.spec_re[i0];
                float ui = ws.spec_im[i0];
                ws.spec_re[i0] = ur + tr;
                ws.spec_im[i0] = ui + ti;
                ws.spec_re[i1] = ur - tr;
                ws.spec_im[i1] = ui - ti;

                tw_idx += tw_stride;
            }
        }
        half_step = step;
        tw_stride >>= 1;
    }

    enum float INV_N = 1.0f / cast(float)FFT_SIZE;
    for (size_t i = 0; i < FFT_SIZE; i++) {
        ws.spec_re[i] *= INV_N;
    }
}
