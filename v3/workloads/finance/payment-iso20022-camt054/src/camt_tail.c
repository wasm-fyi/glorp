#include "camt_tail.h"

_Noreturn void camt_trap(void) {
    __builtin_trap();
}

__attribute__((noinline))
static int32_t mod97_step_tail(
    const uint8_t *buf,
    int32_t idx,
    int32_t len,
    int32_t rem
) {
    if (idx >= len) {
        return rem;
    }
    /* Rearranged order: [4 .. len-1] followed by [0 .. 3] */
    int32_t src_idx = (idx + 4 < len) ? (idx + 4) : (idx + 4 - len);
    uint8_t ch = buf[src_idx];
    if (ch >= '0' && ch <= '9') {
        int32_t next_rem = (rem * 10 + (int32_t)(ch - '0')) % 97;
        __attribute__((musttail))
        return mod97_step_tail(buf, idx + 1, len, next_rem);
    }
    if (ch >= 'A' && ch <= 'Z') {
        int32_t val = (int32_t)(ch - 'A') + 10; /* 10..35 (two decimal digits) */
        int32_t next_rem = (rem * 100 + val) % 97;
        __attribute__((musttail))
        return mod97_step_tail(buf, idx + 1, len, next_rem);
    }
    return -1;
}

int32_t iban_mod97_tail(const uint8_t *buf, int32_t len) {
    if (len < 15 || len > 34) return 0;
    int32_t rem = mod97_step_tail(buf, 0, len, 0);
    return (rem == 1) ? 1 : 0;
}

__attribute__((noinline))
int32_t sax_scan_delim_tail(const uint8_t *buf, int32_t pos, int32_t len, uint8_t target) {
    if (pos >= len) return -1;
    if (buf[pos] == target) return pos;
    __attribute__((musttail))
    return sax_scan_delim_tail(buf, pos + 1, len, target);
}
