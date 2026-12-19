#include <stdarg.h>
#include <stdlib.h>
#include <string.h>

extern double strtod(const char *nptr, char **endptr);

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
