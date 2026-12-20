/*
 * Deterministic freestanding math, string-to-number, and formatting helpers for glorp.
 * Zero host imports; bit-exact across V8 and Wasmtime.
 */
#include "glorp_shim.h"
#include "include/ctype.h"
#include "include/math.h"
#include "include/string.h"
#include "include/stdlib.h"
#include "include/stdio.h"
#include "include/errno.h"

int glorp_errno = 0;

char *strcat(char *dst, const char *src) {
    char *d = dst + strlen(dst);
    while ((*d++ = *src++) != 0) {}
    return dst;
}

char *strncat(char *dst, const char *src, size_t n) {
    char *d = dst + strlen(dst);
    size_t i = 0;
    for (; i < n && src[i]; i++) d[i] = src[i];
    d[i] = 0;
    return dst;
}

size_t strspn(const char *s, const char *accept) {
    size_t n = 0;
    while (s[n] && strchr(accept, s[n])) n++;
    return n;
}

size_t strcspn(const char *s, const char *reject) {
    size_t n = 0;
    while (s[n] && !strchr(reject, s[n])) n++;
    return n;
}

static int digit_val(int c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'z') return c - 'a' + 10;
    if (c >= 'A' && c <= 'Z') return c - 'A' + 10;
    return 99;
}

unsigned long strtoul(const char *nptr, char **endptr, int base) {
    const char *s = nptr;
    while (isspace((unsigned char)*s)) s++;
    int neg = 0;
    if (*s == '-') { neg = 1; s++; }
    else if (*s == '+') s++;
    if (base == 0) {
        if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) { base = 16; s += 2; }
        else if (s[0] == '0') { base = 8; s++; }
        else base = 10;
    } else if (base == 16 && s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) {
        s += 2;
    }
    unsigned long acc = 0;
    const char *start = s;
    while (*s) {
        int d = digit_val((unsigned char)*s);
        if (d >= base) break;
        acc = acc * (unsigned long)base + (unsigned long)d;
        s++;
    }
    if (endptr) *endptr = (char *)(s == start ? nptr : s);
    return neg ? (0UL - acc) : acc;
}

long strtol(const char *nptr, char **endptr, int base) {
    return (long)strtoul(nptr, endptr, base);
}

int atoi(const char *s) { return (int)strtol(s, NULL, 10); }

double strtod(const char *nptr, char **endptr) {
    const char *s = nptr;
    while (isspace((unsigned char)*s)) s++;
    double sign = 1.0;
    if (*s == '-') { sign = -1.0; s++; }
    else if (*s == '+') s++;
    double val = 0.0;
    const char *start = s;
    while (isdigit((unsigned char)*s)) {
        val = val * 10.0 + (double)(*s - '0');
        s++;
    }
    if (*s == '.') {
        s++;
        double scale = 0.1;
        while (isdigit((unsigned char)*s)) {
            val += (double)(*s - '0') * scale;
            scale *= 0.1;
            s++;
        }
    }
    if (s != start && (*s == 'e' || *s == 'E')) {
        const char *es = s + 1;
        int esign = 1;
        if (*es == '-') { esign = -1; es++; }
        else if (*es == '+') es++;
        int exp = 0;
        const char *ed = es;
        while (isdigit((unsigned char)*es)) {
            if (exp < 1000) exp = exp * 10 + (*es - '0');
            es++;
        }
        if (es != ed) {
            s = es;
            double p10 = 1.0;
            for (int i = 0; i < exp && i < 308; i++) p10 *= 10.0;
            val = esign > 0 ? val * p10 : val / p10;
        }
    }
    if (endptr) *endptr = (char *)(s == start ? nptr : s);
    return sign * val;
}

/* Minimal deterministic vsnprintf supporting %s %c %d %u %ld %lu %lld %llu %x %X %p %% */
int vsnprintf(char *str, size_t size, const char *fmt, va_list ap) {
    size_t pos = 0;
    #define PUTCH(ch) do { if (str && size > 0 && pos + 1 < size) str[pos] = (ch); pos++; } while (0)
    for (const char *p = fmt; *p; p++) {
        if (*p != '%') { PUTCH(*p); continue; }
        p++;
        int zero_pad = 0, width = 0;
        if (*p == '-') p++;
        if (*p == '0') { zero_pad = 1; p++; }
        while (isdigit((unsigned char)*p)) { width = width * 10 + (*p - '0'); p++; }
        if (*p == '.') { p++; while (isdigit((unsigned char)*p)) p++; }
        int lcnt = 0;
        while (*p == 'l' || *p == 'z') { lcnt++; p++; }
        char spec = *p;
        if (spec == '%') { PUTCH('%'); }
        else if (spec == 'c') { PUTCH((char)va_arg(ap, int)); }
        else if (spec == 's') {
            const char *s = va_arg(ap, const char *);
            if (!s) s = "(null)";
            while (*s) PUTCH(*s++);
        } else if (spec == 'd' || spec == 'i' || spec == 'u' || spec == 'x' || spec == 'X' || spec == 'p') {
            int is_signed = (spec == 'd' || spec == 'i');
            unsigned long long uv = 0;
            int neg = 0;
            if (spec == 'p') { uv = (unsigned long long)(uintptr_t)va_arg(ap, void *); }
            else if (is_signed) {
                long long sv = lcnt >= 2 ? va_arg(ap, long long) : (lcnt == 1 ? (long long)va_arg(ap, long) : (long long)va_arg(ap, int));
                if (sv < 0) { neg = 1; uv = (unsigned long long)(-(sv + 1)) + 1ULL; }
                else uv = (unsigned long long)sv;
            } else {
                uv = lcnt >= 2 ? va_arg(ap, unsigned long long) : (lcnt == 1 ? (unsigned long long)va_arg(ap, unsigned long) : (unsigned long long)va_arg(ap, unsigned int));
            }
            unsigned int base = (spec == 'x' || spec == 'X' || spec == 'p') ? 16u : 10u;
            const char *digits = (spec == 'X') ? "0123456789ABCDEF" : "0123456789abcdef";
            char buf[32];
            int n = 0;
            if (uv == 0) buf[n++] = '0';
            else { while (uv) { buf[n++] = digits[uv % base]; uv /= base; } }
            int total = n + (neg ? 1 : 0);
            if (neg && zero_pad) PUTCH('-');
            while (total < width) { PUTCH(zero_pad ? '0' : ' '); total++; }
            if (neg && !zero_pad) PUTCH('-');
            while (n > 0) PUTCH(buf[--n]);
        }
    }
    if (str && size > 0) str[pos < size ? pos : size - 1] = '\0';
    return (int)pos;
    #undef PUTCH
}

int snprintf(char *str, size_t size, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int r = vsnprintf(str, size, fmt, ap);
    va_end(ap);
    return r;
}

int sprintf(char *str, const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    int r = vsnprintf(str, (size_t)0x7fffffff, fmt, ap);
    va_end(ap);
    return r;
}

/* Deterministic IEEE-754 elementary math functions */
double fmod(double x, double y) {
    if (y == 0.0 || isnan(x) || isnan(y) || isinf(x)) return NAN;
    return x - trunc(x / y) * y;
}

float fmodf(float x, float y) { return (float)fmod((double)x, (double)y); }

double ldexp(double x, int exp) {
    while (exp > 0) { x *= 2.0; exp--; }
    while (exp < 0) { x *= 0.5; exp++; }
    return x;
}

double frexp(double x, int *exp) {
    if (x == 0.0) { *exp = 0; return 0.0; }
    int e = 0;
    double ax = fabs(x);
    while (ax >= 1.0) { ax *= 0.5; e++; }
    while (ax < 0.5) { ax *= 2.0; e--; }
    *exp = e;
    return x < 0.0 ? -ax : ax;
}

static double reduce_pi(double x) {
    const double TWO_PI = 6.283185307179586476925286766559;
    x = fmod(x, TWO_PI);
    if (x > M_PI) x -= TWO_PI;
    if (x < -M_PI) x += TWO_PI;
    return x;
}

double sin(double x) {
    x = reduce_pi(x);
    double sign = 1.0;
    if (x > M_PI * 0.5) x = M_PI - x;
    else if (x < -M_PI * 0.5) x = -M_PI - x;
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k <= 9; k++) {
        term *= -x2 / (double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sign * sum;
}

double cos(double x) { return sin(x + M_PI * 0.5); }
double tan(double x) { return sin(x) / cos(x); }

double atan(double x) {
    int neg = 0, inv = 0;
    if (x < 0.0) { neg = 1; x = -x; }
    if (x > 1.0) { inv = 1; x = 1.0 / x; }
    /* Reduce further via tan(a+b) */
    int shifted = 0;
    const double SQRT3_M1 = 0.73205080756887729352;
    const double SQRT3 = 1.73205080756887729352;
    if (x > 0.2679491924311227) {
        x = (SQRT3 * x - 1.0) / (SQRT3 + x);
        shifted = 1;
    }
    double x2 = x * x;
    double term = x, sum = x;
    for (int k = 1; k <= 12; k++) {
        term *= -x2;
        sum += term / (double)(2 * k + 1);
    }
    if (shifted) sum += M_PI / 6.0;
    if (inv) sum = M_PI * 0.5 - sum;
    (void)SQRT3_M1;
    return neg ? -sum : sum;
}

double atan2(double y, double x) {
    if (x > 0.0) return atan(y / x);
    if (x < 0.0 && y >= 0.0) return atan(y / x) + M_PI;
    if (x < 0.0 && y < 0.0) return atan(y / x) - M_PI;
    if (y > 0.0) return M_PI * 0.5;
    if (y < 0.0) return -M_PI * 0.5;
    return 0.0;
}

double exp(double x) {
    if (x > 709.0) return INFINITY;
    if (x < -745.0) return 0.0;
    const double LN2 = 0.693147180559945309417232121458;
    int k = (int)floor(x / LN2 + 0.5);
    double r = x - (double)k * LN2;
    double term = 1.0, sum = 1.0;
    for (int i = 1; i <= 16; i++) {
        term *= r / (double)i;
        sum += term;
    }
    return ldexp(sum, k);
}

double log(double x) {
    if (x <= 0.0) return x == 0.0 ? -INFINITY : NAN;
    int e = 0;
    double m = frexp(x, &e);
    if (m < 0.7071067811865476) { m *= 2.0; e--; }
    double t = (m - 1.0) / (m + 1.0);
    double t2 = t * t;
    double term = t, sum = t;
    for (int k = 1; k <= 14; k++) {
        term *= t2;
        sum += term / (double)(2 * k + 1);
    }
    const double LN2 = 0.693147180559945309417232121458;
    return 2.0 * sum + (double)e * LN2;
}

double pow(double x, double y) {
    if (y == 0.0) return 1.0;
    if (x == 0.0) return 0.0;
    if (x < 0.0) {
        double iy = trunc(y);
        if (iy == y) {
            double r = exp(y * log(-x));
            return (((long long)iy) & 1LL) ? -r : r;
        }
        return NAN;
    }
    return exp(y * log(x));
}

float sinf(float x) { return (float)sin((double)x); }
float cosf(float x) { return (float)cos((double)x); }
float expf(float x) { return (float)exp((double)x); }
float logf(float x) { return (float)log((double)x); }
float powf(float x, float y) { return (float)pow((double)x, (double)y); }
