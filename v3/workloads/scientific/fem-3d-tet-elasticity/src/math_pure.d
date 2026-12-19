module math_pure;

@nogc nothrow:

pure double absD(double x) {
    return x < 0.0 ? -x : x;
}

pure double sqrtD(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

pure long qroundD(double x) {
    return cast(long)(x >= 0.0 ? (x + 0.5) : (x - 0.5));
}
