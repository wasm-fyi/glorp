module http_date;

nothrow @nogc extern(C):

struct HttpDate {
    ushort year;
    ubyte month;
    ubyte day;
    ubyte hour;
    ubyte minute;
    ubyte second;
    bool valid;
    long epochSeconds;
}

private bool isDigit(char c) {
    return c >= '0' && c <= '9';
}

private char toLower(char c) {
    return (c >= 'A' && c <= 'Z') ? cast(char)(c + 32) : c;
}

private int parse2(const(char)* p) {
    if (!isDigit(p[0]) || !isDigit(p[1])) return -1;
    return (p[0] - '0') * 10 + (p[1] - '0');
}

private int parseSpaceOrDigit2(const(char)* p) {
    if (!isDigit(p[1])) return -1;
    if (p[0] == ' ') return p[1] - '0';
    if (!isDigit(p[0])) return -1;
    return (p[0] - '0') * 10 + (p[1] - '0');
}

private int parse4(const(char)* p) {
    int acc = 0;
    for (int i = 0; i < 4; i++) {
        if (!isDigit(p[i])) return -1;
        acc = acc * 10 + (p[i] - '0');
    }
    return acc;
}

private int parseMonth3(const(char)* p) {
    uint tag = (cast(uint)toLower(p[0]) << 16) |
               (cast(uint)toLower(p[1]) << 8) |
               cast(uint)toLower(p[2]);
    switch (tag) {
        case 0x6a616e: return 1;
        case 0x666562: return 2;
        case 0x6d6172: return 3;
        case 0x617072: return 4;
        case 0x6d6179: return 5;
        case 0x6a756e: return 6;
        case 0x6a756c: return 7;
        case 0x617567: return 8;
        case 0x736570: return 9;
        case 0x6f6374: return 10;
        case 0x6e6f76: return 11;
        case 0x646563: return 12;
        default: return -1;
    }
}

private bool isLeap(int y) {
    return (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0);
}

private int daysInMonth(int y, int m) {
    switch (m) {
        case 1: case 3: case 5: case 7: case 8: case 10: case 12: return 31;
        case 4: case 6: case 9: case 11: return 30;
        case 2: return isLeap(y) ? 29 : 28;
        default: return 0;
    }
}

private long civilToEpoch(int year, int month, int day, int hh, int mm, int ss) {
    long y = cast(long)year - (month <= 2 ? 1 : 0);
    long era = (y >= 0 ? y : y - 399) / 400;
    long yoe = y - era * 400;
    long mAdj = cast(long)month + (month > 2 ? -3 : 9);
    long doy = (153 * mAdj + 2) / 5 + cast(long)day - 1;
    long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    long days = era * 146097 + doe - 719468;
    return days * 86400L + cast(long)hh * 3600L + cast(long)mm * 60L + cast(long)ss;
}

private HttpDate buildValidated(int year, int month, int day, int hh, int mm, int ss) {
    HttpDate d;
    d.valid = false;
    d.epochSeconds = 0;
    if (year < 1601 || year > 9999) return d;
    if (month < 1 || month > 12) return d;
    if (day < 1 || day > daysInMonth(year, month)) return d;
    if (hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59) return d;
    d.year = cast(ushort)year;
    d.month = cast(ubyte)month;
    d.day = cast(ubyte)day;
    d.hour = cast(ubyte)hh;
    d.minute = cast(ubyte)mm;
    d.second = cast(ubyte)ss;
    d.valid = true;
    d.epochSeconds = civilToEpoch(year, month, day, hh, mm, ss);
    return d;
}

HttpDate parseHttpDate(const(char)* raw, size_t len) {
    HttpDate invalid;
    invalid.valid = false;
    invalid.epochSeconds = 0;

    if (raw is null || len == 0) return invalid;

    // Trim surrounding ASCII spaces
    size_t s = 0;
    size_t e = len;
    while (s < e && (raw[s] == ' ' || raw[s] == '\t')) s++;
    while (e > s && (raw[e - 1] == ' ' || raw[e - 1] == '\t')) e--;
    const(char)* p = raw + s;
    size_t n = e - s;

    // Format 1: IMF-fixdate -> "Sun, 06 Nov 1994 08:49:37 GMT" (len == 29)
    if (n == 29 && p[3] == ',' && p[4] == ' ' && p[7] == ' ' && p[11] == ' ' &&
        p[16] == ' ' && p[19] == ':' && p[22] == ':' && p[25] == ' ' &&
        p[26] == 'G' && p[27] == 'M' && p[28] == 'T') {
        int day = parse2(p + 5);
        int mon = parseMonth3(p + 8);
        int year = parse4(p + 12);
        int hh = parse2(p + 17);
        int mm = parse2(p + 20);
        int ss = parse2(p + 23);
        return buildValidated(year, mon, day, hh, mm, ss);
    }

    // Format 3: asctime() -> "Sun Nov  6 08:49:37 1994" (len == 24)
    if (n == 24 && p[3] == ' ' && p[7] == ' ' && p[10] == ' ' &&
        p[13] == ':' && p[16] == ':' && p[19] == ' ') {
        int mon = parseMonth3(p + 4);
        int day = parseSpaceOrDigit2(p + 8);
        int hh = parse2(p + 11);
        int mm = parse2(p + 14);
        int ss = parse2(p + 17);
        int year = parse4(p + 20);
        return buildValidated(year, mon, day, hh, mm, ss);
    }

    // Format 2: obsolete RFC 850 -> "<Weekday>, DD-Mon-YY HH:MM:SS GMT"
    size_t comma = 0;
    while (comma < n && p[comma] != ',') comma++;
    if (comma >= 6 && comma <= 9 && comma + 24 == n &&
        p[comma + 1] == ' ' && p[comma + 4] == '-' && p[comma + 8] == '-' &&
        p[comma + 11] == ' ' && p[comma + 14] == ':' && p[comma + 17] == ':' &&
        p[comma + 20] == ' ' && p[comma + 21] == 'G' && p[comma + 22] == 'M' && p[comma + 23] == 'T') {
        // Note: comma + 23 == n means last index is comma + 22!
        int day = parse2(p + comma + 2);
        int mon = parseMonth3(p + comma + 5);
        int yy = parse2(p + comma + 9);
        int hh = parse2(p + comma + 12);
        int mm = parse2(p + comma + 15);
        int ss = parse2(p + comma + 18);
        if (yy < 0) return invalid;
        int year = (yy >= 70) ? (1900 + yy) : (2000 + yy);
        return buildValidated(year, mon, day, hh, mm, ss);
    }

    return invalid;
}
