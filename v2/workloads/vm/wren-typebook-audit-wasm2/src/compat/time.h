#ifndef _GLORP_COMPAT_TIME_H
#define _GLORP_COMPAT_TIME_H

typedef long clock_t;
#define CLOCKS_PER_SEC ((clock_t)1000000)

static inline clock_t clock(void) {
    return 0;
}

#endif
