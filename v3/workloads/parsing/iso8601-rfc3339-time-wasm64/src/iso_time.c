#include "iso_time.h"

static inline bool is_digit(char c) { return c >= '0' && c <= '9'; }

static bool parse_fixed_digits(const char *s, size_t count, uint32_t *out) {
    uint32_t v = 0;
    for (size_t i = 0; i < count; i++) {
        if (!is_digit(s[i])) return false;
        v = v * 10u + (uint32_t)(s[i] - '0');
    }
    *out = v;
    return true;
}

bool iso_is_leap_year(int32_t y) {
    return (y % 4 == 0) && ((y % 100 != 0) || (y % 400 == 0));
}

uint8_t iso_days_in_month(int32_t y, uint8_t m) {
    static const uint8_t kDays[12] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
    if (m < 1 || m > 12) return 0;
    if (m == 2 && iso_is_leap_year(y)) return 29;
    return kDays[m - 1];
}

/* Howard Hinnant's days_from_civil (civil 1970-01-01 -> 0) */
static int64_t days_from_civil(int32_t y, uint8_t m, uint8_t d) {
    int64_t yr = (int64_t)y - (m <= 2 ? 1 : 0);
    int64_t era = (yr >= 0 ? yr : yr - 399) / 400;
    uint32_t yoe = (uint32_t)(yr - era * 400);
    uint32_t doy = (153u * (m + (m > 2 ? (uint32_t)-3 : 9u)) + 2u) / 5u + d - 1u;
    uint32_t doe = yoe * 365u + yoe / 4u - yoe / 100u + doy;
    return era * 146097 + (int64_t)doe - 719468;
}

static void civil_from_days(int64_t z, int32_t *out_y, uint8_t *out_m, uint8_t *out_d) {
    z += 719468;
    int64_t era = (z >= 0 ? z : z - 146096) / 146097;
    uint32_t doe = (uint32_t)(z - era * 146097);
    uint32_t yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    int64_t y = (int64_t)yoe + era * 400;
    uint32_t doy = doe - (365u * yoe + yoe / 4u - yoe / 100u);
    uint32_t mp = (5u * doy + 2u) / 153u;
    uint32_t d = doy - (153u * mp + 2u) / 5u + 1u;
    uint32_t m = mp + (mp < 10 ? 3u : (uint32_t)-9);
    *out_y = (int32_t)(y + (m <= 2 ? 1 : 0));
    *out_m = (uint8_t)m;
    *out_d = (uint8_t)d;
}

uint8_t iso_day_of_week(int64_t unix_days) {
    /* 1970-01-01 was Thursday (4); returns 0=Sun..6=Sat */
    int64_t r = (unix_days + 4) % 7;
    if (r < 0) r += 7;
    return (uint8_t)r;
}

Rfc3339DateTime parse_rfc3339(const char *s, size_t len) {
    Rfc3339DateTime dt = {0};
    if (!s || len < 20) return dt;

    uint32_t y, m, d, hh, mm, ss;
    if (!parse_fixed_digits(s + 0, 4, &y)) return dt;
    if (s[4] != '-') return dt;
    if (!parse_fixed_digits(s + 5, 2, &m)) return dt;
    if (s[7] != '-') return dt;
    if (!parse_fixed_digits(s + 8, 2, &d)) return dt;

    char sep = s[10];
    if (sep != 'T' && sep != 't' && sep != ' ') return dt;

    if (!parse_fixed_digits(s + 11, 2, &hh)) return dt;
    if (s[13] != ':') return dt;
    if (!parse_fixed_digits(s + 14, 2, &mm)) return dt;
    if (s[16] != ':') return dt;
    if (!parse_fixed_digits(s + 17, 2, &ss)) return dt;

    if (m < 1 || m > 12) return dt;
    if (d < 1 || d > iso_days_in_month((int32_t)y, (uint8_t)m)) return dt;
    if (hh > 23 || mm > 59 || ss > 60) return dt;

    size_t pos = 19;
    uint32_t ns = 0;
    if (pos < len && s[pos] == '.') {
        pos++;
        if (pos >= len || !is_digit(s[pos])) return dt;
        uint32_t scale = 100000000u;
        while (pos < len && is_digit(s[pos])) {
            if (scale > 0) {
                ns += (uint32_t)(s[pos] - '0') * scale;
                scale /= 10u;
            }
            pos++;
        }
    }

    if (pos >= len) return dt;

    int16_t offset_min = 0;
    bool unknown_off = false;
    if (s[pos] == 'Z' || s[pos] == 'z') {
        pos++;
    } else if (s[pos] == '+' || s[pos] == '-') {
        int sign = (s[pos] == '-') ? -1 : 1;
        pos++;
        if (pos + 5 > len) return dt;
        uint32_t oh, om;
        if (!parse_fixed_digits(s + pos, 2, &oh)) return dt;
        if (s[pos + 2] != ':') return dt;
        if (!parse_fixed_digits(s + pos + 3, 2, &om)) return dt;
        if (oh > 23 || om > 59) return dt;
        pos += 5;
        offset_min = (int16_t)(sign * (int)(oh * 60u + om));
        if (sign < 0 && oh == 0 && om == 0) unknown_off = true;
    } else {
        return dt;
    }

    if (pos != len) return dt;

    /* Validate leap second: UTC time-of-day must be 23:59 */
    if (ss == 60) {
        int32_t utc_tod = (int32_t)(hh * 60u + mm) - (int32_t)offset_min;
        int32_t mod_tod = ((utc_tod % 1440) + 1440) % 1440;
        if (mod_tod != 23 * 60 + 59) return dt;
        dt.is_leap_second = true;
    }

    dt.year = (int32_t)y;
    dt.month = (uint8_t)m;
    dt.day = (uint8_t)d;
    dt.hour = (uint8_t)hh;
    dt.minute = (uint8_t)mm;
    dt.second = (uint8_t)ss;
    dt.nanosec = ns;
    dt.offset_min = offset_min;
    dt.unknown_offset = unknown_off;
    dt.valid = true;
    return dt;
}

int64_t rfc3339_to_unix_ns(const Rfc3339DateTime *dt) {
    if (!dt->valid) return 0;
    int64_t days = days_from_civil(dt->year, dt->month, dt->day);
    int64_t sec_part = (int64_t)dt->hour * 3600 + (int64_t)dt->minute * 60 + (int64_t)dt->second;
    int64_t utc_sec = days * 86400 + sec_part - (int64_t)dt->offset_min * 60;
    return utc_sec * 1000000000LL + (int64_t)dt->nanosec;
}

static bool parse_uint_var(const char *s, size_t len, size_t *pos, uint32_t *out) {
    size_t start = *pos;
    uint32_t v = 0;
    while (*pos < len && is_digit(s[*pos])) {
        if (v > 100000000u) return false;
        v = v * 10u + (uint32_t)(s[*pos] - '0');
        (*pos)++;
    }
    if (*pos == start) return false;
    *out = v;
    return true;
}

IsoDuration parse_iso8601_duration(const char *s, size_t len) {
    IsoDuration dur = {0};
    if (!s || len < 2) return dur;

    size_t pos = 0;
    dur.sign = 1;
    if (s[pos] == '+' || s[pos] == '-') {
        if (s[pos] == '-') dur.sign = -1;
        pos++;
    }
    if (pos >= len || s[pos] != 'P') return dur;
    pos++;
    if (pos >= len) return dur; /* bare "P" invalid */

    bool in_time = false;
    bool seen_any = false;
    /* Track strict field order: Y(0), M(1), W(2), D(3), T, H(4), M(5), S(6) */
    int last_stage = -1;

    while (pos < len) {
        if (s[pos] == 'T') {
            if (in_time) return dur;
            in_time = true;
            pos++;
            if (pos >= len) return dur; /* trailing "T" invalid */
            continue;
        }

        uint32_t val = 0;
        if (!parse_uint_var(s, len, &pos, &val)) return dur;

        uint32_t frac_ns = 0;
        bool has_frac = false;
        if (pos < len && (s[pos] == '.' || s[pos] == ',')) {
            pos++;
            if (pos >= len || !is_digit(s[pos])) return dur;
            has_frac = true;
            uint32_t scale = 100000000u;
            while (pos < len && is_digit(s[pos])) {
                if (scale > 0) {
                    frac_ns += (uint32_t)(s[pos] - '0') * scale;
                    scale /= 10u;
                }
                pos++;
            }
        }

        if (pos >= len) return dur;
        char des = s[pos++];

        if (!in_time) {
            if (has_frac) return dur; /* ISO 8601 allows fractions only on smallest unit (seconds here) */
            int stage = -1;
            if (des == 'Y') { stage = 0; dur.years = val; }
            else if (des == 'M') { stage = 1; dur.months = val; }
            else if (des == 'W') { stage = 2; dur.weeks = val; }
            else if (des == 'D') { stage = 3; dur.days = val; }
            else return dur;
            if (stage <= last_stage) return dur;
            last_stage = stage;
            seen_any = true;
        } else {
            int stage = -1;
            if (des == 'H' && !has_frac) { stage = 4; dur.hours = val; }
            else if (des == 'M' && !has_frac) { stage = 5; dur.minutes = val; }
            else if (des == 'S') { stage = 6; dur.seconds = val; dur.nanosec = frac_ns; }
            else return dur;
            if (stage <= last_stage) return dur;
            last_stage = stage;
            seen_any = true;
        }
    }

    if (!seen_any) return dur;
    dur.valid = true;
    return dur;
}

Rfc3339DateTime add_iso_duration(const Rfc3339DateTime *dt, const IsoDuration *dur) {
    Rfc3339DateTime out = *dt;
    if (!dt->valid || !dur->valid) {
        out.valid = false;
        return out;
    }

    int64_t total_months = (int64_t)dt->year * 12 + (int64_t)(dt->month - 1) +
                           (int64_t)dur->sign * ((int64_t)dur->years * 12 + (int64_t)dur->months);
    int64_t ny = total_months >= 0 ? (total_months / 12) : ((total_months - 11) / 12);
    int64_t nm0 = total_months - ny * 12;
    uint8_t nm = (uint8_t)(nm0 + 1);
    uint8_t max_d = iso_days_in_month((int32_t)ny, nm);
    uint8_t nd = dt->day > max_d ? max_d : dt->day;

    int64_t days = days_from_civil((int32_t)ny, nm, nd);
    int64_t delta_days = (int64_t)dur->sign * ((int64_t)dur->weeks * 7 + (int64_t)dur->days);
    days += delta_days;

    int64_t sec_tod = (int64_t)dt->hour * 3600 + (int64_t)dt->minute * 60 +
                      (int64_t)(dt->second == 60 ? 59 : dt->second);
    int64_t ns_total = (int64_t)dt->nanosec + (int64_t)dur->sign * (int64_t)dur->nanosec;
    while (ns_total < 0) { ns_total += 1000000000LL; sec_tod -= 1; }
    while (ns_total >= 1000000000LL) { ns_total -= 1000000000LL; sec_tod += 1; }

    sec_tod += (int64_t)dur->sign * ((int64_t)dur->hours * 3600 + (int64_t)dur->minutes * 60 + (int64_t)dur->seconds);
    int64_t extra_days = sec_tod >= 0 ? (sec_tod / 86400) : ((sec_tod - 86399) / 86400);
    days += extra_days;
    sec_tod -= extra_days * 86400;

    civil_from_days(days, &out.year, &out.month, &out.day);
    out.hour = (uint8_t)(sec_tod / 3600);
    out.minute = (uint8_t)((sec_tod % 3600) / 60);
    out.second = (uint8_t)(sec_tod % 60);
    out.nanosec = (uint32_t)ns_total;
    out.is_leap_second = false;
    out.valid = true;
    return out;
}
