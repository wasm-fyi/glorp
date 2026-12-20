module cad_math;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;

fn double dabs(double x) {
    return x < 0.0 ? -x : x;
}

fn double dsqrt(double x) {
    if (x <= 0.0) return 0.0;
    double g = x > 1.0 ? x * 0.5 : 1.0;
    for (int i = 0; i < 16; i++) {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn double reduce_pi(double x) {
    long k = (long)(x / TWO_PI);
    double r = x - (double)k * TWO_PI;
    while (r > PI) r -= TWO_PI;
    while (r < -PI) r += TWO_PI;
    return r;
}

fn double dsin(double x) {
    double r = reduce_pi(x);
    if (r > HALF_PI) {
        r = PI - r;
    } else if (r < -HALF_PI) {
        r = -PI - r;
    }
    double r2 = r * r;
    double term = r;
    double sum = r;
    for (int k = 1; k <= 10; k++) {
        term *= -r2 / (double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

fn double dcos(double x) {
    return dsin(x + HALF_PI);
}

fn double datan(double z) {
    if (z < 0.0) return -datan(-z);
    if (z > 1.0) return HALF_PI - datan(1.0 / z);
    if (z > 0.2679491924311227) {
        double s3 = 1.7320508075688772;
        return (PI / 6.0) + datan((z * s3 - 1.0) / (s3 + z));
    }
    double z2 = z * z;
    double term = z;
    double sum = z;
    for (int k = 1; k <= 11; k++) {
        term *= -z2;
        sum += term / (double)(2 * k + 1);
    }
    return sum;
}

fn double datan2(double y, double x) {
    if (x > 0.0) return datan(y / x);
    if (x < 0.0) {
        if (y >= 0.0) return datan(y / x) + PI;
        return datan(y / x) - PI;
    }
    if (y > 0.0) return HALF_PI;
    if (y < 0.0) return -HALF_PI;
    return 0.0;
}

fn int dround_i32(double x) {
    return (int)(x + (x >= 0.0 ? 0.5 : -0.5));
}

fn int parse_i32(char* s, uint len) {
    uint i = 0;
    while (i < len && (s[i] == ' ' || s[i] == '\t')) i++;
    int sign = 1;
    if (i < len && s[i] == '-') {
        sign = -1;
        i++;
    } else if (i < len && s[i] == '+') {
        i++;
    }
    int val = 0;
    while (i < len && s[i] >= '0' && s[i] <= '9') {
        val = val * 10 + (int)(s[i] - '0');
        i++;
    }
    return sign * val;
}

fn double parse_f64(char* s, uint len) {
    uint i = 0;
    while (i < len && (s[i] == ' ' || s[i] == '\t')) i++;
    double sign = 1.0;
    if (i < len && s[i] == '-') {
        sign = -1.0;
        i++;
    } else if (i < len && s[i] == '+') {
        i++;
    }
    double val = 0.0;
    while (i < len && s[i] >= '0' && s[i] <= '9') {
        val = val * 10.0 + (double)(s[i] - '0');
        i++;
    }
    if (i < len && s[i] == '.') {
        i++;
        double scale = 0.1;
        while (i < len && s[i] >= '0' && s[i] <= '9') {
            val += (double)(s[i] - '0') * scale;
            scale *= 0.1;
            i++;
        }
    }
    if (i < len && (s[i] == 'e' || s[i] == 'E')) {
        i++;
        bool eneg = false;
        if (i < len && s[i] == '-') { eneg = true; i++; }
        else if (i < len && s[i] == '+') { i++; }
        int exp = 0;
        while (i < len && s[i] >= '0' && s[i] <= '9') {
            if (exp < 200) exp = exp * 10 + (int)(s[i] - '0');
            i++;
        }
        double p10 = 1.0;
        for (int k = 0; k < exp; k++) p10 *= 10.0;
        val = eneg ? (val / p10) : (val * p10);
    }
    return sign * val;
}
