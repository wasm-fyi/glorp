module daycount;

extern(C) @nogc nothrow:

enum DayCount : ubyte {
    ACT_360 = 0,
    ACT_365F = 1,
    THIRTY_360_US = 2,
}

struct DateYMD {
    int year;
    int month; // 1..12
    int day;   // 1..31
}

/// Howard Hinnant days-from-civil algorithm (days since 1970-01-01).
int date_to_serial(int y, int m, int d) {
    int yy = y - (m <= 2 ? 1 : 0);
    int era = (yy >= 0 ? yy : yy - 399) / 400;
    int yoe = yy - era * 400;
    int doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    int doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + doe - 719468;
}

DateYMD serial_to_date(int z) {
    int zz = z + 719468;
    int era = (zz >= 0 ? zz : zz - 146096) / 146097;
    int doe = zz - era * 146097;
    int yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    int y = yoe + era * 400;
    int doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    int mp = (5 * doy + 2) / 153;
    int d = doy - (153 * mp + 2) / 5 + 1;
    int m = mp + (mp < 10 ? 3 : -9);
    y += (m <= 2 ? 1 : 0);
    return DateYMD(y, m, d);
}

/// 0 = Sunday, 1 = Monday, ..., 6 = Saturday (1970-01-01 was Thursday = 4).
int day_of_week(int serial) {
    int w = (serial + 4) % 7;
    return w < 0 ? w + 7 : w;
}

bool is_us_business_day(int serial) {
    int dow = day_of_week(serial);
    if (dow == 0 || dow == 6) return false;
    DateYMD ymd = serial_to_date(serial);
    // Fixed US Federal/SIFMA holidays (simplified observed checks)
    if (ymd.month == 1 && ymd.day == 1) return false;    // New Year's Day
    if (ymd.month == 7 && ymd.day == 4) return false;    // Independence Day
    if (ymd.month == 12 && ymd.day == 25) return false;  // Christmas Day
    if (ymd.month == 11 && dow == 4 && ymd.day >= 22 && ymd.day <= 28) return false; // Thanksgiving
    return true;
}

int adjust_modified_following(int serial) {
    if (is_us_business_day(serial)) return serial;
    DateYMD orig = serial_to_date(serial);
    int fwd = serial;
    while (!is_us_business_day(fwd)) fwd++;
    DateYMD fwd_d = serial_to_date(fwd);
    if (fwd_d.month == orig.month) return fwd;
    int bwd = serial;
    while (!is_us_business_day(bwd)) bwd--;
    return bwd;
}

int days_in_month(int y, int m) {
    static immutable int[12] mdays = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    if (m == 2 && ((y % 4 == 0 && y % 100 != 0) || (y % 400 == 0))) return 29;
    return mdays[m - 1];
}

int add_months_mod_following(int start_serial, int months) {
    DateYMD s = serial_to_date(start_serial);
    int total_m = (s.month - 1) + months;
    int ny = s.year + total_m / 12;
    int nm = (total_m % 12) + 1;
    int maxd = days_in_month(ny, nm);
    int nd = s.day > maxd ? maxd : s.day;
    return adjust_modified_following(date_to_serial(ny, nm, nd));
}

double year_fraction(int d1, int d2, DayCount dc) {
    if (d2 <= d1) return 0.0;
    if (dc == DayCount.ACT_360) {
        return cast(double)(d2 - d1) / 360.0;
    } else if (dc == DayCount.ACT_365F) {
        return cast(double)(d2 - d1) / 365.0;
    } else {
        DateYMD a = serial_to_date(d1);
        DateYMD b = serial_to_date(d2);
        int da = a.day == 31 ? 30 : a.day;
        int db = (b.day == 31 && da == 30) ? 30 : b.day;
        int days = 360 * (b.year - a.year) + 30 * (b.month - a.month) + (db - da);
        return cast(double)days / 360.0;
    }
}
