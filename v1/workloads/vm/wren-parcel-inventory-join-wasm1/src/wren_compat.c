#include <math.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <ctype.h>

double round(double x) {
    if (x >= 0.0) return floor(x + 0.5);
    return ceil(x - 0.5);
}

double cbrt(double x) {
    if (x == 0.0) return 0.0;
    double sign = x < 0.0 ? -1.0 : 1.0;
    double a = fabs(x);
    double y = exp(log(a) / 3.0);
    for (int i = 0; i < 3; i++) {
        y = (2.0 * y + a / (y * y)) / 3.0;
    }
    return sign * y;
}

double log2(double x) {
    return log(x) * 1.44269504088896340736;
}

double asin(double x) {
    if (x <= -1.0) return -M_PI * 0.5;
    if (x >= 1.0) return M_PI * 0.5;
    return atan2(x, sqrt(1.0 - x * x));
}

double acos(double x) {
    if (x <= -1.0) return M_PI;
    if (x >= 1.0) return 0.0;
    return atan2(sqrt(1.0 - x * x), x);
}

double modf(double x, double *iptr) {
    double ip = trunc(x);
    if (iptr) *iptr = ip;
    return x - ip;
}

double fmin(double x, double y) {
    if (isnan(x)) return y;
    if (isnan(y)) return x;
    return x < y ? x : y;
}

double fmax(double x, double y) {
    if (isnan(x)) return y;
    if (isnan(y)) return x;
    return x > y ? x : y;
}

long long strtoll(const char *nptr, char **endptr, int base) {
    const char *s = nptr;
    while (isspace((unsigned char)*s)) s++;
    int neg = 0;
    if (*s == '-') { neg = 1; s++; }
    else if (*s == '+') { s++; }

    if ((base == 0 || base == 16) && s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
        s += 2;
        base = 16;
    } else if (base == 0 && s[0] == '0') {
        base = 8;
    } else if (base == 0) {
        base = 10;
    }

    unsigned long long acc = 0;
    const char *start = s;
    for (; *s; s++) {
        int c = (unsigned char)*s;
        int d = -1;
        if (c >= '0' && c <= '9') d = c - '0';
        else if (c >= 'a' && c <= 'z') d = c - 'a' + 10;
        else if (c >= 'A' && c <= 'Z') d = c - 'A' + 10;
        if (d < 0 || d >= base) break;
        acc = acc * (unsigned long long)base + (unsigned long long)d;
    }
    if (endptr) *endptr = (char *)(s == start ? nptr : s);
    return neg ? -(long long)acc : (long long)acc;
}

int vsprintf(char *str, const char *fmt, va_list ap) {
    return vsnprintf(str, 4096, fmt, ap);
}

int printf(const char *fmt, ...) {
    (void)fmt;
    return 0;
}
