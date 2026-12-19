module complex64;

import math_det;

@nogc nothrow pure @safe:

struct C64 {
    double re;
    double im;
}

C64 c64(double re, double im) {
    return C64(re, im);
}

C64 cAdd(C64 a, C64 b) {
    return C64(a.re + b.re, a.im + b.im);
}

C64 cSub(C64 a, C64 b) {
    return C64(a.re - b.re, a.im - b.im);
}

C64 cMul(C64 a, C64 b) {
    return C64(a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re);
}

C64 cScale(C64 a, double s) {
    return C64(a.re * s, a.im * s);
}

double cAbs2(C64 a) {
    return a.re * a.re + a.im * a.im;
}

double cAbs(C64 a) {
    double ar = detFabs(a.re);
    double ai = detFabs(a.im);
    double m = ar > ai ? ar : ai;
    if (m == 0.0) return 0.0;
    double rr = a.re / m;
    double ri = a.im / m;
    return m * detSqrt(rr * rr + ri * ri);
}

C64 cDiv(C64 a, C64 b) {
    double br = detFabs(b.re);
    double bi = detFabs(b.im);
    if (br >= bi) {
        double r = b.im / b.re;
        double den = b.re + b.im * r;
        return C64((a.re + a.im * r) / den, (a.im - a.re * r) / den);
    } else {
        double r = b.re / b.im;
        double den = b.im + b.re * r;
        return C64((a.re * r + a.im) / den, (a.im * r - a.re) / den);
    }
}

C64 cSqrt(C64 z) {
    double r = cAbs(z);
    if (r == 0.0) return C64(0.0, 0.0);
    if (z.re >= 0.0) {
        double u = detSqrt(0.5 * (r + z.re));
        double v = z.im / (2.0 * u);
        return C64(u, v);
    } else {
        double v = detSqrt(0.5 * (r - z.re));
        if (z.im < 0.0) v = -v;
        double u = z.im / (2.0 * v);
        return C64(u, v);
    }
}
