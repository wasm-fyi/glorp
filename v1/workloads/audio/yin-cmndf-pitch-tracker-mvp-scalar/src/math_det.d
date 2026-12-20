module math_det;

@nogc nothrow:

enum double PI_D = 3.14159265358979323846;
enum double TWO_PI_D = 6.28318530717958647692;

pragma(inline, true)
double fabsD(double x) {
    return x < 0.0 ? -x : x;
}

double sinD(double xIn) {
    double x = xIn;
    long k = cast(long)(x / TWO_PI_D);
    x -= cast(double)k * TWO_PI_D;
    if (x > PI_D) x -= TWO_PI_D;
    if (x < -PI_D) x += TWO_PI_D;
    if (x > PI_D * 0.5) {
        x = PI_D - x;
    } else if (x < -PI_D * 0.5) {
        x = -PI_D - x;
    }
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int i = 1; i <= 9; i++) {
        term *= -x2 / cast(double)((2 * i) * (2 * i + 1));
        sum += term;
    }
    return sum;
}
