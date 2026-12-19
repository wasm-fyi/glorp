#include "sct_inst.h"

typedef struct {
    char c0;
    char c1;
    uint8_t len;
} IbanCountryLen;

static const IbanCountryLen IBAN_COUNTRY_LENS[] = {
    { 'D', 'E', 22 }, { 'F', 'R', 27 }, { 'E', 'S', 24 }, { 'I', 'T', 27 },
    { 'N', 'L', 18 }, { 'B', 'E', 16 }, { 'A', 'T', 20 }, { 'P', 'T', 25 },
    { 'I', 'E', 22 }, { 'F', 'I', 18 }, { 'L', 'U', 20 }, { 'G', 'R', 27 },
    { 'S', 'K', 24 }, { 'S', 'I', 19 }, { 'E', 'E', 20 }, { 'L', 'T', 20 },
    { 'L', 'V', 21 }, { 'M', 'T', 31 }, { 'C', 'Y', 28 }, { 'H', 'R', 21 }
};

static int is_upper_alpha(char c) { return c >= 'A' && c <= 'Z'; }
static int is_digit(char c)       { return c >= '0' && c <= '9'; }
static int is_alnum_upper(char c) { return is_upper_alpha(c) || is_digit(c); }

/* ISO 20022 basic Latin subset allowed in SEPA pacs.008 remittance/names */
static int is_iso20022_char(char c) {
    if (is_alnum_upper(c) || (c >= 'a' && c <= 'z') || c == ' ') return 1;
    switch (c) {
        case '/': case '-': case '?': case ':': case '(':
        case ')': case '.': case ',': case '\'': case '+':
            return 1;
        default:
            return 0;
    }
}

static int validate_iban(const char *iban) {
    size_t len = 0;
    while (len < 35 && iban[len] != '\0') ++len;
    if (len < 15 || len > 34) return 0;

    int expected_len = -1;
    size_t n_countries = sizeof(IBAN_COUNTRY_LENS) / sizeof(IBAN_COUNTRY_LENS[0]);
    for (size_t i = 0; i < n_countries; ++i) {
        if (IBAN_COUNTRY_LENS[i].c0 == iban[0] && IBAN_COUNTRY_LENS[i].c1 == iban[1]) {
            expected_len = (int)IBAN_COUNTRY_LENS[i].len;
            break;
        }
    }
    if (expected_len < 0 || (int)len != expected_len) return 0;
    if (!is_digit(iban[2]) || !is_digit(iban[3])) return 0;

    /* ISO 13616 / ISO 7064 Mod 97-10: move first 4 chars to end, expand A..Z -> 10..35 */
    uint32_t rem = 0;
    for (size_t idx = 0; idx < len; ++idx) {
        char c = iban[(idx + 4) % len];
        if (is_digit(c)) {
            rem = (rem * 10u + (uint32_t)(c - '0')) % 97u;
        } else if (is_upper_alpha(c)) {
            uint32_t v = (uint32_t)(c - 'A' + 10);
            rem = (rem * 100u + v) % 97u;
        } else {
            return 0;
        }
    }
    return rem == 1u;
}

static int validate_bic(const char *bic) {
    size_t len = 0;
    while (len < 12 && bic[len] != '\0') ++len;
    if (len != 8 && len != 11) return 0;
    for (size_t i = 0; i < 6; ++i) {
        if (!is_upper_alpha(bic[i])) return 0;
    }
    for (size_t i = 6; i < len; ++i) {
        if (!is_alnum_upper(bic[i])) return 0;
    }
    return 1;
}

__attribute__((noinline))
static int32_t decode_signed_sla_delta(const SctInstMessage *msg) {
    /* Force sign-extending loads (i32.load8_s / i32.load16_s or i32.extend8_s) */
    int32_t skew = (int32_t)msg->clock_skew_ms;
    int32_t tz_min = (int32_t)msg->tz_quarter_hours * 15;
    int64_t raw_delta = msg->settle_utc_ms - msg->origin_utc_ms + (int64_t)skew;
    if (tz_min < -720 || tz_min > 840) return -1;
    if (raw_delta < 0) return -1;
    if (raw_delta > (int64_t)INT32_MAX) return INT32_MAX;
    return (int32_t)raw_delta;
}

int32_t c_validate_sct_inst(const SctInstMessage *msg) {
    if (msg->currency[0] != 'E' || msg->currency[1] != 'U' ||
        msg->currency[2] != 'R' || msg->currency[3] != '\0') {
        return SCT_ERR_FF01;
    }
    if (msg->amount_cents <= 0 || msg->amount_cents > SCT_CEILING_CENTS) {
        return SCT_ERR_AM02;
    }

    int32_t sla_ms = decode_signed_sla_delta(msg);
    if (sla_ms < 0 || (int64_t)sla_ms > SCT_SLA_MAX_MS) {
        return SCT_ERR_AB05;
    }

    if (!validate_iban(msg->debtor_iban) || !validate_iban(msg->creditor_iban)) {
        return SCT_ERR_AC01;
    }
    if (!validate_bic(msg->debtor_bic) || !validate_bic(msg->creditor_bic)) {
        return SCT_ERR_RC01;
    }

    for (size_t i = 0; i < 64 && msg->remittance[i] != '\0'; ++i) {
        if (!is_iso20022_char(msg->remittance[i])) {
            return SCT_ERR_FF01;
        }
    }

    return SCT_OK;
}
