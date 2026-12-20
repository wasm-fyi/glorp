#include "glorp_shim.h"
#include <ctype.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static double pow10_pos(int e) {
    double r = 1.0;
    double base = 10.0;
    while (e > 0) {
        if (e & 1) r *= base;
        base *= base;
        e >>= 1;
    }
    return r;
}

double strtod(const char *nptr, char **endptr) {
    const char *s = nptr;
    while (isspace((unsigned char)*s)) s++;
    double sign = 1.0;
    if (*s == '-') { sign = -1.0; s++; }
    else if (*s == '+') s++;

    uint64_t mant = 0;
    int mant_digits = 0;
    int frac_exp = 0;
    bool saw_digit = false;

    while (isdigit((unsigned char)*s)) {
        saw_digit = true;
        if (mant_digits < 19) {
            mant = mant * 10ULL + (uint64_t)(*s - '0');
            mant_digits++;
        } else {
            frac_exp++;
        }
        s++;
    }
    if (*s == '.') {
        s++;
        while (isdigit((unsigned char)*s)) {
            saw_digit = true;
            if (mant_digits < 19) {
                mant = mant * 10ULL + (uint64_t)(*s - '0');
                mant_digits++;
                frac_exp--;
            }
            s++;
        }
    }
    int exp10 = frac_exp;
    if (saw_digit && (*s == 'e' || *s == 'E')) {
        const char *es = s + 1;
        int esign = 1;
        if (*es == '-') { esign = -1; es++; }
        else if (*es == '+') es++;
        int e = 0;
        const char *ed = es;
        while (isdigit((unsigned char)*es)) {
            if (e < 1000) e = e * 10 + (*es - '0');
            es++;
        }
        if (es != ed) {
            s = es;
            exp10 += esign * e;
        }
    }
    if (endptr) *endptr = (char *)(saw_digit ? s : nptr);
    if (!saw_digit || mant == 0) return sign < 0.0 ? -0.0 : 0.0;

    double val = (double)mant;
    if (exp10 > 0) {
        if (exp10 > 308) return sign * INFINITY;
        val *= pow10_pos(exp10);
    } else if (exp10 < 0) {
        int ae = -exp10;
        if (ae > 308) {
            val /= pow10_pos(308);
            ae -= 308;
            if (ae > 40) return 0.0;
        }
        val /= pow10_pos(ae);
    }
    return sign * val;
}

int glorp_format_double_g(char *buf, size_t cap, double d, int prec) {
    if (cap == 0) return 0;
    if (prec < 1) prec = 1;
    if (prec > 17) prec = 17;

    if (isnan(d)) return snprintf(buf, cap, "null");
    if (isinf(d)) return snprintf(buf, cap, "null");
    if (d == 0.0) {
        uint64_t bits = 0;
        memcpy(&bits, &d, 8);
        if (bits >> 63) return snprintf(buf, cap, "-0");
        return snprintf(buf, cap, "0");
    }

    size_t pos = 0;
    if (d < 0.0) {
        if (pos + 1 < cap) buf[pos] = '-';
        pos++;
        d = -d;
    }

    /* Normalize d into [1.0, 10.0) with base-10 exponent */
    int exp10 = 0;
    if (d >= 10.0) {
        while (d >= 1e16) { d *= 1e-16; exp10 += 16; }
        while (d >= 10.0) { d *= 0.1; exp10 += 1; }
    } else if (d < 1.0) {
        while (d < 1e-15) { d *= 1e16; exp10 -= 16; }
        while (d < 1.0) { d *= 10.0; exp10 -= 1; }
    }

    /* Scale to prec significant digits and round half to even/nearest */
    double scale = pow10_pos(prec - 1);
    double scaled = d * scale;
    uint64_t mant = (uint64_t)(scaled + 0.5);
    uint64_t limit = (uint64_t)pow10_pos(prec);
    if (mant >= limit) {
        mant /= 10ULL;
        exp10++;
    }

    char digits[24];
    for (int i = prec - 1; i >= 0; i--) {
        digits[i] = (char)('0' + (mant % 10ULL));
        mant /= 10ULL;
    }
    int len = prec;
    while (len > 1 && digits[len - 1] == '0') len--;

    if (exp10 >= -4 && exp10 < prec) {
        int int_digits = exp10 + 1;
        if (int_digits <= 0) {
            if (pos + 1 < cap) buf[pos] = '0'; pos++;
            if (pos + 1 < cap) buf[pos] = '.'; pos++;
            for (int z = 0; z < -int_digits; z++) {
                if (pos + 1 < cap) buf[pos] = '0'; pos++;
            }
            for (int i = 0; i < len; i++) {
                if (pos + 1 < cap) buf[pos] = digits[i]; pos++;
            }
        } else if (int_digits >= len) {
            for (int i = 0; i < len; i++) {
                if (pos + 1 < cap) buf[pos] = digits[i]; pos++;
            }
            for (int z = len; z < int_digits; z++) {
                if (pos + 1 < cap) buf[pos] = '0'; pos++;
            }
        } else {
            for (int i = 0; i < int_digits; i++) {
                if (pos + 1 < cap) buf[pos] = digits[i]; pos++;
            }
            if (pos + 1 < cap) buf[pos] = '.'; pos++;
            for (int i = int_digits; i < len; i++) {
                if (pos + 1 < cap) buf[pos] = digits[i]; pos++;
            }
        }
    } else {
        if (pos + 1 < cap) buf[pos] = digits[0]; pos++;
        if (len > 1) {
            if (pos + 1 < cap) buf[pos] = '.'; pos++;
            for (int i = 1; i < len; i++) {
                if (pos + 1 < cap) buf[pos] = digits[i]; pos++;
            }
        }
        if (pos + 1 < cap) buf[pos] = 'e'; pos++;
        if (pos + 1 < cap) buf[pos] = (exp10 >= 0) ? '+' : '-'; pos++;
        int ae = exp10 >= 0 ? exp10 : -exp10;
        if (ae >= 100) {
            if (pos + 1 < cap) buf[pos] = (char)('0' + (ae / 100)); pos++;
            if (pos + 1 < cap) buf[pos] = (char)('0' + ((ae / 10) % 10)); pos++;
            if (pos + 1 < cap) buf[pos] = (char)('0' + (ae % 10)); pos++;
        } else {
            if (pos + 1 < cap) buf[pos] = (char)('0' + (ae / 10)); pos++;
            if (pos + 1 < cap) buf[pos] = (char)('0' + (ae % 10)); pos++;
        }
    }

    buf[pos < cap ? pos : cap - 1] = '\0';
    return (int)pos;
}

int vsnprintf(char *str, size_t size, const char *fmt, va_list ap) {
    size_t pos = 0;
    #define PUTCH(ch) do { if (str && size > 0 && pos + 1 < size) str[pos] = (ch); pos++; } while (0)
    for (const char *p = fmt; *p; p++) {
        if (*p != '%') { PUTCH(*p); continue; }
        p++;
        int zero_pad = 0, width = 0, prec = -1;
        if (*p == '-') p++;
        if (*p == '0') { zero_pad = 1; p++; }
        while (isdigit((unsigned char)*p)) { width = width * 10 + (*p - '0'); p++; }
        if (*p == '.') {
            p++;
            prec = 0;
            while (isdigit((unsigned char)*p)) { prec = prec * 10 + (*p - '0'); p++; }
        }
        int lcnt = 0;
        while (*p == 'l' || *p == 'z') { lcnt++; p++; }
        char spec = *p;
        if (spec == '%') { PUTCH('%'); }
        else if (spec == 'c') { PUTCH((char)va_arg(ap, int)); }
        else if (spec == 's') {
            const char *s = va_arg(ap, const char *);
            if (!s) s = "(null)";
            while (*s) PUTCH(*s++);
        } else if (spec == 'g' || spec == 'G' || spec == 'f') {
            double d = va_arg(ap, double);
            char fbuf[32];
            int flen = glorp_format_double_g(fbuf, sizeof(fbuf), d, prec > 0 ? prec : 6);
            for (int i = 0; i < flen; i++) PUTCH(fbuf[i]);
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

int sscanf(const char *str, const char *fmt, ...) {
    if (!str || !fmt) return 0;
    va_list ap;
    va_start(ap, fmt);
    int matched = 0;
    if (strcmp(fmt, "%lg") == 0 || strcmp(fmt, "%lf") == 0) {
        double *out = va_arg(ap, double *);
        char *end = NULL;
        double v = strtod(str, &end);
        if (end != str) {
            *out = v;
            matched = 1;
        }
    }
    va_end(ap);
    return matched;
}
