module math_f64;

const double LN2 = 0.69314718055994530942;

fn double dabs(double x) {
    return x < 0.0 ? -x : x;
}

fn double clampd(double x, double lo, double hi) {
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn double dexp(double x) {
    if (x > 40.0) x = 40.0;
    if (x < -40.0) return 0.0;
    int k = (int)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - (double)k * LN2;
    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 15; i++) {
        term *= r / (double)i;
        sum += term;
    }
    while (k > 0) { sum *= 2.0; k--; }
    while (k < 0) { sum *= 0.5; k++; }
    return sum;
}

fn double dln(double x) {
    if (x <= 0.0) return -40.0;
    int k = 0;
    double m = x;
    while (m >= 1.4142135623730951) {
        m *= 0.5;
        k++;
    }
    while (m < 0.7071067811865476) {
        m *= 2.0;
        k--;
    }
    // atanh series: ln(m) = 2 * sum_{n=0} u^(2n+1)/(2n+1), u = (m-1)/(m+1)
    double u = (m - 1.0) / (m + 1.0);
    double u2 = u * u;
    double term = u;
    double sum = u;
    for (int n = 1; n <= 11; n++) {
        term *= u2;
        sum += term / (double)(2 * n + 1);
    }
    return 2.0 * sum + (double)k * LN2;
}

fn double sigmoid(double z) {
    if (z >= 0.0) {
        double ez = dexp(-z);
        return 1.0 / (1.0 + ez);
    }
    double ez = dexp(z);
    return ez / (1.0 + ez);
}
