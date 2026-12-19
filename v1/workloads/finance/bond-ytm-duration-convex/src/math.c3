module bmath;

const double LN2 = 0.69314718055994530942;

fn double fabs(double x) {
    return x < 0.0 ? -x : x;
}

fn double exp_d(double x) {
    if (x > 700.0) return 1e300;
    if (x < -700.0) return 0.0;
    int k = (int)(x / LN2 + (x >= 0.0 ? 0.5 : -0.5));
    double r = x - (double)k * LN2;

    double term = 1.0;
    double sum = 1.0;
    for (int i = 1; i <= 14; i++) {
        term *= r / (double)i;
        sum += term;
    }
    if (k > 0) {
        for (int i = 0; i < k; i++) sum *= 2.0;
    } else if (k < 0) {
        for (int i = 0; i < -k; i++) sum *= 0.5;
    }
    return sum;
}

fn double ln_d(double x) {
    if (x <= 0.0) return -1e300;
    int k = 0;
    while (x >= 1.4142135623730951) {
        x *= 0.5;
        k++;
    }
    while (x < 0.7071067811865476) {
        x *= 2.0;
        k--;
    }
    double y = (x - 1.0) / (x + 1.0);
    double y2 = y * y;
    double term = y;
    double sum = 0.0;
    for (int n = 1; n <= 19; n += 2) {
        sum += term / (double)n;
        term *= y2;
    }
    return 2.0 * sum + (double)k * LN2;
}

fn double pow_pos(double base, double exponent) {
    if (base <= 0.0) return 0.0;
    return exp_d(exponent * ln_d(base));
}
