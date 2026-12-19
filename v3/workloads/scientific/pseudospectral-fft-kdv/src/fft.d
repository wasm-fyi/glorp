module fft;

import types;

extern (C) @nogc nothrow {
    void rt_sincos(double x, double* s_out, double* c_out);
}

void initFFT(ref KdvWorkspace ws) @nogc nothrow {
    enum size_t half = N_GRID / 2;
    for (size_t k = 0; k < half; k++) {
        double angle = TWO_PI * cast(double)k / cast(double)N_GRID;
        double s = 0.0, c = 0.0;
        rt_sincos(angle, &s, &c);
        ws.tw_fwd[k] = C64(c, -s);
        ws.tw_inv[k] = C64(c, s);
    }

    // 8-bit bit reversal for N_GRID = 256
    for (size_t i = 0; i < N_GRID; i++) {
        size_t x = i;
        size_t r = 0;
        for (int b = 0; b < 8; b++) {
            r = (r << 1) | (x & 1);
            x >>= 1;
        }
        ws.bitrev[i] = cast(ushort)r;
    }
}

private void runRadix2(ref KdvWorkspace ws, C64* buf, bool inverse) @nogc nothrow {
    for (size_t i = 0; i < N_GRID; i++) {
        size_t j = ws.bitrev[i];
        if (i < j) {
            C64 tmp = buf[i];
            buf[i] = buf[j];
            buf[j] = tmp;
        }
    }

    const(C64)* tw = inverse ? ws.tw_inv.ptr : ws.tw_fwd.ptr;
    size_t tw_stride = N_GRID >> 1;

    for (size_t half = 1; half < N_GRID; half <<= 1) {
        size_t step = half << 1;
        for (size_t group = 0; group < N_GRID; group += step) {
            size_t tw_idx = 0;
            for (size_t k = 0; k < half; k++) {
                size_t i0 = group + k;
                size_t i1 = i0 + half;
                C64 w = tw[tw_idx];
                C64 v = buf[i1];
                double tr = v.re * w.re - v.im * w.im;
                double ti = v.re * w.im + v.im * w.re;
                C64 u = buf[i0];
                buf[i0] = C64(u.re + tr, u.im + ti);
                buf[i1] = C64(u.re - tr, u.im - ti);
                tw_idx += tw_stride;
            }
        }
        tw_stride >>= 1;
    }

    if (inverse) {
        double inv_n = 1.0 / cast(double)N_GRID;
        for (size_t i = 0; i < N_GRID; i++) {
            buf[i].re *= inv_n;
            buf[i].im *= inv_n;
        }
    }
}

void fftForward(ref KdvWorkspace ws, const(C64)* src, C64* dst) @nogc nothrow {
    for (size_t i = 0; i < N_GRID; i++) {
        dst[i] = src[i];
    }
    runRadix2(ws, dst, false);
}

void fftInverse(ref KdvWorkspace ws, const(C64)* src, C64* dst) @nogc nothrow {
    for (size_t i = 0; i < N_GRID; i++) {
        dst[i] = src[i];
    }
    runRadix2(ws, dst, true);
}
