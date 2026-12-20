module calendar;

struct DateTime
{
    int year;
    ichar month;   // 1..12
    ichar day;     // 1..31
    ichar hour;    // 0..23
    ichar minute;  // 0..59
    ichar second;  // 0..59
    ichar dow;     // 0=Sun..6=Sat
}

fn bool is_leap_year(int year) @inline
{
    if (year % 4 != 0) return false;
    if (year % 100 != 0) return true;
    return (year % 400) == 0;
}

fn int days_in_month(int year, int month) @inline
{
    switch (month)
    {
        case 1: case 3: case 5: case 7: case 8: case 10: case 12:
            return 31;
        case 4: case 6: case 9: case 11:
            return 30;
        case 2:
            return is_leap_year(year) ? 29 : 28;
        default:
            return 0;
    }
}

// Howard Hinnant's civil-from-days algorithm (exact over proleptic Gregorian calendar)
fn DateTime epoch_to_datetime(long unix_sec, short tz_minutes) @noinline
{
    long local_sec = unix_sec + (long)tz_minutes * 60;
    long days = local_sec / 86400;
    long rem = local_sec % 86400;
    if (rem < 0)
    {
        rem += 86400;
        days -= 1;
    }

    long z = days + 719468;
    long era = (z >= 0 ? z : z - 146096) / 146097;
    long doe = z - era * 146097;
    long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    long y = yoe + era * 400;
    long doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    long mp = (5 * doy + 2) / 153;
    long d = doy - (153 * mp + 2) / 5 + 1;
    long m = mp + (mp < 10 ? 3 : -9);
    if (m <= 2) y += 1;

    // 1970-01-01 was Thursday (4)
    long dow_raw = (days + 4) % 7;
    if (dow_raw < 0) dow_raw += 7;

    DateTime dt;
    dt.year = (int)y;
    dt.month = (ichar)m;
    dt.day = (ichar)d;
    dt.hour = (ichar)(rem / 3600);
    dt.minute = (ichar)((rem % 3600) / 60);
    dt.second = (ichar)(rem % 60);
    dt.dow = (ichar)dow_raw;
    return dt;
}

fn long datetime_to_epoch(DateTime* dt, short tz_minutes) @noinline
{
    long y = (long)dt.year;
    long m = (long)dt.month;
    long d = (long)dt.day;
    if (m <= 2) y -= 1;
    long era = (y >= 0 ? y : y - 399) / 400;
    long yoe = y - era * 400;
    long doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    long days = era * 146097 + doe - 719468;

    long local_sec = days * 86400
        + (long)dt.hour * 3600
        + (long)dt.minute * 60
        + (long)dt.second;
    return local_sec - (long)tz_minutes * 60;
}

// 0=Sun..6=Sat for given (year, month, day)
fn int day_of_week(int year, int month, int day) @inline
{
    long y = (long)year;
    long m = (long)month;
    long d = (long)day;
    if (m <= 2) y -= 1;
    long era = (y >= 0 ? y : y - 399) / 400;
    long yoe = y - era * 400;
    long doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    long days = era * 146097 + doe - 719468;
    long w = (days + 4) % 7;
    if (w < 0) w += 7;
    return (int)w;
}

// Nearest weekday (Mon..Fri) within the same month for target_day
fn int nearest_weekday_dom(int year, int month, int target_day)
{
    int dim = days_in_month(year, month);
    int d = target_day;
    if (d > dim) d = dim;
    if (d < 1) d = 1;
    int w = day_of_week(year, month, d);
    if (w == 6) // Saturday -> Friday unless d == 1 (then Monday d+2)
    {
        return (d > 1) ? (d - 1) : (d + 2);
    }
    if (w == 0) // Sunday -> Monday unless d == dim (then Friday d-2)
    {
        return (d < dim) ? (d + 1) : (d - 2);
    }
    return d;
}

fn int last_weekday_dom(int year, int month)
{
    int dim = days_in_month(year, month);
    int w = day_of_week(year, month, dim);
    if (w == 6) return dim - 1;
    if (w == 0) return dim - 2;
    return dim;
}
