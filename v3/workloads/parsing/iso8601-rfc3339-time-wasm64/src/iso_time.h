#ifndef ISO_TIME_H
#define ISO_TIME_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    int32_t year;
    uint8_t month;
    uint8_t day;
    uint8_t hour;
    uint8_t minute;
    uint8_t second;
    uint32_t nanosec;
    int16_t offset_min;
    bool unknown_offset;
    bool is_leap_second;
    bool valid;
} Rfc3339DateTime;

typedef struct {
    int8_t sign;
    uint32_t years;
    uint32_t months;
    uint32_t weeks;
    uint32_t days;
    uint32_t hours;
    uint32_t minutes;
    uint32_t seconds;
    uint32_t nanosec;
    bool valid;
} IsoDuration;

bool iso_is_leap_year(int32_t y);
uint8_t iso_days_in_month(int32_t y, uint8_t m);

Rfc3339DateTime parse_rfc3339(const char *s, size_t len);
int64_t rfc3339_to_unix_ns(const Rfc3339DateTime *dt);
uint8_t iso_day_of_week(int64_t unix_days);

IsoDuration parse_iso8601_duration(const char *s, size_t len);
Rfc3339DateTime add_iso_duration(const Rfc3339DateTime *dt, const IsoDuration *dur);

#endif
