#include "glorp_shim.h"
#include "iso_time.h"
#include <string.h>

static const char *const kTimestamps[] = {
    "1970-01-01T00:00:00Z",
    "2026-12-18T15:19:00.123456789Z",
    "2024-02-29t23:59:59.5-08:00",
    "2000-02-29T12:00:00+05:30",
    "2016-12-31T23:59:60Z",
    "2016-12-31T18:59:60-05:00",
    "1999-01-01 00:00:00-00:00",
    "2026-06-30T23:59:60+00:00",
    "2025-03-01T09:15:30.004Z",
    "1985-04-12T23:20:50.52Z",
    "1996-12-19T16:39:57-08:00",
    // Invalid / rejected timestamps
    "1900-02-29T00:00:00Z",     // 1900 not leap year
    "2100-02-29T00:00:00Z",     // 2100 not leap year
    "2026-04-31T00:00:00Z",     // April has 30 days
    "2026-13-01T00:00:00Z",     // month 13
    "2026-01-01T24:00:00Z",     // hour 24 invalid in RFC 3339
    "2026-12-31T23:59:60+01:00", // leap second not at 23:59 UTC
    "2026-12-18T15:19:00.",     // trailing dot without digits
    "2026-12-18T15:19:00+24:00", // invalid offset hour
    "2026-12-18T15:19:00",      // missing timezone
    "2026-12-18T15:19:00Zx",    // trailing garbage
};

static const char *const kDurations[] = {
    "P3Y6M4DT12H30M5S",
    "P1Y2M3W4DT5H6M7.25S",
    "PT0.000000001S",
    "PT10,5S",
    "P2W",
    "-P1DT2H30M",
    "+P0D",
    "P10Y",
    "PT48H",
    // Invalid durations
    "P",
    "PT",
    "P1DT",
    "P1M2Y",     // wrong order
    "P1.5D",     // fractional non-seconds
    "PT1S2M",    // wrong time order
    "P1W2M",     // M after W
    "PT.5S",     // missing integer part
};

uint64_t benchmark(void) {
    uint64_t h = glorp_fnv1a64_init();
    size_t n_ts = sizeof(kTimestamps) / sizeof(kTimestamps[0]);
    size_t n_dur = sizeof(kDurations) / sizeof(kDurations[0]);

    for (int iter = 0; iter < 300; iter++) {
        Rfc3339DateTime parsed_dts[21];
        for (size_t i = 0; i < n_ts; i++) {
            Rfc3339DateTime dt = parse_rfc3339(kTimestamps[i], strlen(kTimestamps[i]));
            parsed_dts[i] = dt;
            h = glorp_fnv1a64_u64(h, dt.valid ? 1u : 0u);
            h = glorp_fnv1a64_u64(h, dt.is_leap_second ? 1u : 0u);
            h = glorp_fnv1a64_u64(h, dt.unknown_offset ? 1u : 0u);
            if (dt.valid) {
                int64_t ns = rfc3339_to_unix_ns(&dt);
                int64_t days = (ns >= 0 ? ns : ns - 86399999999999LL) / 86400000000000LL;
                uint8_t dow = iso_day_of_week(days);
                h = glorp_fnv1a64_u64(h, (uint64_t)ns);
                h = glorp_fnv1a64_u64(h, dow);
            }
        }

        for (size_t j = 0; j < n_dur; j++) {
            IsoDuration dur = parse_iso8601_duration(kDurations[j], strlen(kDurations[j]));
            h = glorp_fnv1a64_u64(h, dur.valid ? 1u : 0u);
            if (dur.valid) {
                h = glorp_fnv1a64_u64(h, (uint64_t)dur.years + dur.months * 31 + dur.weeks * 7 + dur.days);
                h = glorp_fnv1a64_u64(h, (uint64_t)dur.hours * 3600 + dur.minutes * 60 + dur.seconds);
                h = glorp_fnv1a64_u64(h, dur.nanosec);

                Rfc3339DateTime shifted = add_iso_duration(&parsed_dts[1], &dur);
                h = glorp_fnv1a64_u64(h, (uint64_t)rfc3339_to_unix_ns(&shifted));
            }
        }
    }
    return h;
}
