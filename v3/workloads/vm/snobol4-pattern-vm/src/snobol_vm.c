#include "snobol_vm.h"
#include "glorp_shim.h"
#include "xxhash.h"

static SnCapture g_captures[SN_MAX_CAPTURES];

static int32_t cstr_len(const char *s) {
    int32_t n = 0;
    while (s[n] != '\0') n++;
    return n;
}

static void build_cset_mask(const char *chars, uint64_t *lo, uint64_t *hi) {
    *lo = 0;
    *hi = 0;
    for (int32_t i = 0; chars[i] != '\0'; i++) {
        uint8_t c = (uint8_t)chars[i];
        if (c < 64) *lo |= (1ULL << c);
        else if (c < 128) *hi |= (1ULL << (c - 64));
    }
}

static int32_t p_lit(const char *s) {
    return sn_lit((uint32_t)(uintptr_t)s, cstr_len(s));
}
static int32_t p_any(const char *s) {
    uint64_t lo, hi;
    build_cset_mask(s, &lo, &hi);
    return sn_cset(5, lo, hi);
}
static int32_t p_notany(const char *s) {
    uint64_t lo, hi;
    build_cset_mask(s, &lo, &hi);
    return sn_cset(6, lo, hi);
}
static int32_t p_span(const char *s) {
    uint64_t lo, hi;
    build_cset_mask(s, &lo, &hi);
    return sn_cset(7, lo, hi);
}
static int32_t p_break(const char *s) {
    uint64_t lo, hi;
    build_cset_mask(s, &lo, &hi);
    return sn_cset(8, lo, hi);
}

static int32_t p_seq3(int32_t a, int32_t b, int32_t c) {
    return sn_concat(sn_concat(a, b), c);
}
static int32_t p_seq4(int32_t a, int32_t b, int32_t c, int32_t d) {
    return sn_concat(p_seq3(a, b, c), d);
}

static uint64_t hash_capture(const char *subj, int32_t var_id) {
    SnCapture c = g_captures[var_id];
    if (c.start < 0 || c.end < c.start) return 0;
    return XXH64(subj + c.start, (size_t)(c.end - c.start), (uint64_t)(var_id + 1));
}

uint64_t run_snobol_suite(void) {
    sn_reset((uint32_t)(uintptr_t)g_captures);
    for (int i = 0; i < SN_MAX_CAPTURES; i++) {
        g_captures[i].start = -1;
        g_captures[i].end = -1;
    }

    const char *digits = "0123456789";
    const char *alpha = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_";
    const char *alnum = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789";

    uint64_t acc = 0x534E4F424F4C3430ULL;

    /* Pattern 1: Balanced S-expression / arithmetic extractor:
       IDENT . v0 "=" BAL . v1 ";" */
    int32_t pat_expr = p_seq4(
        sn_assign(p_span(alpha), 0),
        p_lit("="),
        sn_assign(sn_bal(), 1),
        p_lit(";")
    );
    const char *expr_subjects[] = {
        "  foo=(a+(b*(c-1))); tail",
        "bad=(unbalanced; next=(x+(y/2)); end",
        "res=((12+34)*(56-(7+8)));",
        "val=alpha((1+(2*3)),beta(4));"
    };
    for (int i = 0; i < 4; i++) {
        const char *s = expr_subjects[i];
        int32_t m = sn_match(pat_expr, (uint32_t)(uintptr_t)s, cstr_len(s), 0);
        acc = (acc * 1315423911ULL) ^ (uint64_t)(uint32_t)m;
        if (m >= 0) {
            acc ^= hash_capture(s, 0) ^ (hash_capture(s, 1) * 31ULL);
        }
    }

    /* Pattern 2: SNOBOL4 ARBNO + ALT + BREAK + LEN token stream parser:
       POS(0) SPAN(alpha) . v2 ":" ARBNO( (SPAN(digits) | LIT("NA")) "," ) BREAK(";") . v3 ";" RPOS(0) */
    int32_t item = sn_concat(sn_alt(p_span(digits), p_lit("NA")), p_lit(","));
    int32_t pat_rec = p_seq4(
        sn_concat(sn_pos(0), sn_assign(p_span(alpha), 2)),
        p_lit(":"),
        sn_arbno(item),
        sn_concat(sn_assign(p_break(";"), 3), sn_concat(p_lit(";"), sn_rpos(0)))
    );
    const char *rec_subjects[] = {
        "sensor_alpha:12,NA,45,901,END;",
        "motor_beta:NA,NA,7,42,OK;",
        "bad_line:12,34,missing_semi",
        "valve_gamma:100,200,300,NA,DONE;"
    };
    for (int i = 0; i < 4; i++) {
        const char *s = rec_subjects[i];
        int32_t m = sn_match(pat_rec, (uint32_t)(uintptr_t)s, cstr_len(s), 1);
        acc = (acc * 16777619ULL) ^ (uint64_t)(uint32_t)m;
        if (m >= 0) {
            acc ^= hash_capture(s, 2) ^ hash_capture(s, 3);
        }
    }

    /* Pattern 3: Backtracking ARB + FENCE + ABORT semantics */
    int32_t pat_fence = p_seq4(
        p_lit("BEGIN:"),
        sn_fence(),
        sn_assign(sn_arb(), 4),
        p_lit(":END")
    );
    int32_t pat_abort_guard = sn_concat(
        sn_alt(p_lit("ERR"), sn_concat(p_lit("FATAL"), sn_abort())),
        p_lit("_CODE")
    );
    int32_t pat_kw = p_seq4(
        p_any(alpha),
        sn_assign(p_span(alnum), 5),
        sn_len(2),
        p_notany(digits)
    );
    const char *ctrl_subjects[] = {
        "xx BEGIN:payload_data:END yy",
        "xx BEGIN:no_end_marker",
        "FATAL_STOP",
        "ERR_CODE",
        "K1234__Z"
    };
    for (int i = 0; i < 5; i++) {
        const char *s = ctrl_subjects[i];
        int32_t sl = cstr_len(s);
        int32_t m1 = sn_match(pat_fence, (uint32_t)(uintptr_t)s, sl, 0);
        int32_t m2 = sn_match(pat_abort_guard, (uint32_t)(uintptr_t)s, sl, 0);
        int32_t m3 = sn_match(pat_kw, (uint32_t)(uintptr_t)s, sl, 0);
        acc = (acc * 6364136223846793005ULL) ^
              ((uint64_t)(uint32_t)m1 << 32) ^
              ((uint64_t)(uint32_t)m2 << 16) ^
              (uint64_t)(uint32_t)m3;
        if (m1 >= 0) acc ^= hash_capture(s, 4);
        if (m3 >= 0) acc ^= hash_capture(s, 5);
    }

    uint64_t stats[4];
    stats[0] = acc;
    stats[1] = (uint64_t)sn_stat_steps();
    stats[2] = (uint64_t)sn_stat_backtracks();
    stats[3] = (uint64_t)sn_stat_captures();
    return XXH64(stats, sizeof(stats), 0x534E4F4234ULL);
}
