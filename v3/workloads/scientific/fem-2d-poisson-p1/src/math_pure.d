module math_pure;

@nogc nothrow:

enum double PI = 3.14159265358979323846;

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

pure double sinD(double x) {
    enum double TWO_PI = 2.0 * PI;
    long k = cast(long)(x / TWO_PI);
    x -= cast(double)k * TWO_PI;
    if (x > PI) x -= TWO_PI;
    if (x < -PI) x += TWO_PI;
    if (x > 0.5 * PI) x = PI - x;
    else if (x < -0.5 * PI) x = -PI - x;

    double x2 = x * x;
    return x * (1.0 + x2 * (-0.16666666666666666 +
           x2 * (0.008333333333333333 +
           x2 * (-0.0001984126984126984 +
           x2 * (0.00000275573192239859 - 0.00000002505210838544 * x2)))));
}

pure double cosD(double x) {
    return sinD(x + 0.5 * PI);
}

pure long qroundD(double x) {
    return cast(long)(x >= 0.0 ? (x + 0.5) : (x - 0.5));
}
