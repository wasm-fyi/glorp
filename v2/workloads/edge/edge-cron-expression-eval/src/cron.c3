module cron;
import calendar;

const int ERR_OK = 0;
const int ERR_SYNTAX = 1;
const int ERR_RANGE = 2;
const int ERR_FIELDS = 3;

const uint DOM_LAST      = 1 << 0;
const uint DOM_LAST_OFF  = 1 << 1;
const uint DOM_LAST_W    = 1 << 2;
const uint DOM_NEAR_W    = 1 << 3;
const uint DOM_WILDCARD  = 1 << 4;
const uint DOW_WILDCARD  = 1 << 5;

struct CronSchedule
{
    ulong sec_mask;   // bits 0..59
    ulong min_mask;   // bits 0..59
    ulong hr_mask;    // bits 0..23
    ulong dom_mask;   // bits 1..31
    ulong mon_mask;   // bits 1..12
    ulong dow_mask;   // bits 0..6 (0=Sun..6=Sat)
    ulong dow_last_mask; // bits 0..6 for <dow>L
    ulong[5] dow_nth_mask; // bits 0..6 for <dow>#1..5
    uint flags;
    ichar dom_last_offset; // for L-n (signed offset)
    ichar dom_weekday_target; // for nW
    short tz_minutes;
}

struct FireResult
{
    long timestamp;
    int status;
}

fn int to_upper_ascii(int c) @inline
{
    if (c >= 'a' && c <= 'z') return c - 32;
    return c;
}

fn int match_month_name(char* s, int len)
{
    if (len < 3) return -1;
    int a = to_upper_ascii((int)s[0]);
    int b = to_upper_ascii((int)s[1]);
    int c = to_upper_ascii((int)s[2]);
    if (a == 'J' && b == 'A' && c == 'N') return 1;
    if (a == 'F' && b == 'E' && c == 'B') return 2;
    if (a == 'M' && b == 'A' && c == 'R') return 3;
    if (a == 'A' && b == 'P' && c == 'R') return 4;
    if (a == 'M' && b == 'A' && c == 'Y') return 5;
    if (a == 'J' && b == 'U' && c == 'N') return 6;
    if (a == 'J' && b == 'U' && c == 'L') return 7;
    if (a == 'A' && b == 'U' && c == 'G') return 8;
    if (a == 'S' && b == 'E' && c == 'P') return 9;
    if (a == 'O' && b == 'C' && c == 'T') return 10;
    if (a == 'N' && b == 'O' && c == 'V') return 11;
    if (a == 'D' && b == 'E' && c == 'C') return 12;
    return -1;
}

fn int match_dow_name(char* s, int len)
{
    if (len < 3) return -1;
    int a = to_upper_ascii((int)s[0]);
    int b = to_upper_ascii((int)s[1]);
    int c = to_upper_ascii((int)s[2]);
    if (a == 'S' && b == 'U' && c == 'N') return 0;
    if (a == 'M' && b == 'O' && c == 'N') return 1;
    if (a == 'T' && b == 'U' && c == 'E') return 2;
    if (a == 'W' && b == 'E' && c == 'D') return 3;
    if (a == 'T' && b == 'H' && c == 'U') return 4;
    if (a == 'F' && b == 'R' && c == 'I') return 5;
    if (a == 'S' && b == 'A' && c == 'T') return 6;
    return -1;
}

fn int parse_uint(char* s, int len, int* out_val)
{
    if (len <= 0) return -1;
    int v = 0;
    for (int i = 0; i < len; i++)
    {
        char ch = s[i];
        if (ch < '0' || ch > '9') return -1;
        v = v * 10 + (int)(ch - '0');
        if (v > 10000) return -1;
    }
    *out_val = v;
    return 0;
}

fn int parse_atom(char* s, int len, int field_idx, int* out_val)
{
    if (len <= 0) return -1;
    if (s[0] >= '0' && s[0] <= '9')
    {
        if (parse_uint(s, len, out_val) != 0) return -1;
        if (field_idx == 5 && *out_val == 7) *out_val = 0; // Sunday alias 7 -> 0
        return 0;
    }
    if (field_idx == 4 && len == 3)
    {
        int m = match_month_name(s, len);
        if (m > 0) { *out_val = m; return 0; }
    }
    if (field_idx == 5 && len == 3)
    {
        int d = match_dow_name(s, len);
        if (d >= 0) { *out_val = d; return 0; }
    }
    return -1;
}

fn int parse_numeric_field(char* tok, int len, int min_v, int max_v, int field_idx, CronSchedule* sched, ulong* out_mask)
{
    ulong mask = 0;
    int pos = 0;
    while (pos < len)
    {
        int comma = pos;
        while (comma < len && tok[comma] != ',') comma++;
        int seg_len = comma - pos;
        if (seg_len <= 0) return ERR_SYNTAX;
        char* seg = tok + pos;

        // Special DOM modifiers
        if (field_idx == 3)
        {
            if (seg_len == 1 && (seg[0] == 'L' || seg[0] == 'l'))
            {
                sched.flags |= DOM_LAST;
                pos = comma + 1;
                continue;
            }
            if (seg_len == 2 && to_upper_ascii((int)seg[0]) == 'L' && to_upper_ascii((int)seg[1]) == 'W')
            {
                sched.flags |= DOM_LAST_W;
                pos = comma + 1;
                continue;
            }
            if (seg_len >= 3 && to_upper_ascii((int)seg[0]) == 'L' && seg[1] == '-')
            {
                int off = 0;
                if (parse_uint(seg + 2, seg_len - 2, &off) != 0) return ERR_SYNTAX;
                if (off < 1 || off > 30) return ERR_RANGE;
                sched.flags |= DOM_LAST_OFF;
                sched.dom_last_offset = (ichar)(-off);
                pos = comma + 1;
                continue;
            }
            if (seg_len >= 2 && to_upper_ascii((int)seg[seg_len - 1]) == 'W')
            {
                int wd = 0;
                if (parse_uint(seg, seg_len - 1, &wd) != 0) return ERR_SYNTAX;
                if (wd < 1 || wd > 31) return ERR_RANGE;
                sched.flags |= DOM_NEAR_W;
                sched.dom_weekday_target = (ichar)wd;
                pos = comma + 1;
                continue;
            }
        }

        // Special DOW modifiers (<dow>L, <dow>#<n>)
        if (field_idx == 5)
        {
            if (seg_len >= 2 && to_upper_ascii((int)seg[seg_len - 1]) == 'L')
            {
                int dv = 0;
                if (parse_atom(seg, seg_len - 1, 5, &dv) != 0) return ERR_SYNTAX;
                if (dv < 0 || dv > 6) return ERR_RANGE;
                sched.dow_last_mask |= ((ulong)1 << dv);
                pos = comma + 1;
                continue;
            }
            int hash_idx = -1;
            for (int k = 0; k < seg_len; k++) { if (seg[k] == '#') { hash_idx = k; break; } }
            if (hash_idx >= 0)
            {
                int dv = 0;
                int nth = 0;
                if (parse_atom(seg, hash_idx, 5, &dv) != 0) return ERR_SYNTAX;
                if (parse_uint(seg + hash_idx + 1, seg_len - hash_idx - 1, &nth) != 0) return ERR_SYNTAX;
                if (dv < 0 || dv > 6 || nth < 1 || nth > 5) return ERR_RANGE;
                sched.dow_nth_mask[nth - 1] |= ((ulong)1 << dv);
                pos = comma + 1;
                continue;
            }
        }

        // Split /step
        int slash = -1;
        for (int k = 0; k < seg_len; k++) { if (seg[k] == '/') { slash = k; break; } }
        int step = 1;
        int lhs_len = seg_len;
        if (slash >= 0)
        {
            lhs_len = slash;
            if (parse_uint(seg + slash + 1, seg_len - slash - 1, &step) != 0) return ERR_SYNTAX;
            if (step <= 0) return ERR_RANGE;
        }
        if (lhs_len <= 0) return ERR_SYNTAX;

        int r_start = min_v;
        int r_end = max_v;

        if ((lhs_len == 1 && (seg[0] == '*' || seg[0] == '?')))
        {
            if (field_idx == 3 && slash < 0) sched.flags |= DOM_WILDCARD;
            if (field_idx == 5 && slash < 0) sched.flags |= DOW_WILDCARD;
        }
        else
        {
            int dash = -1;
            for (int k = 0; k < lhs_len; k++) { if (seg[k] == '-') { dash = k; break; } }
            if (dash >= 0)
            {
                if (parse_atom(seg, dash, field_idx, &r_start) != 0) return ERR_SYNTAX;
                if (parse_atom(seg + dash + 1, lhs_len - dash - 1, field_idx, &r_end) != 0) return ERR_SYNTAX;
            }
            else
            {
                if (parse_atom(seg, lhs_len, field_idx, &r_start) != 0) return ERR_SYNTAX;
                r_end = (slash >= 0) ? max_v : r_start;
            }
        }

        if (r_start < min_v || r_end > max_v || r_start > r_end) return ERR_RANGE;
        for (int v = r_start; v <= r_end; v += step)
        {
            mask |= ((ulong)1 << v);
        }

        pos = comma + 1;
    }

    *out_mask = mask;
    return ERR_OK;
}

fn int compile_cron(char* expr, short tz_minutes, CronSchedule* out_sched)
{
    for (int i = 0; i < 5; i++) out_sched.dow_nth_mask[i] = 0;
    out_sched.sec_mask = 0;
    out_sched.min_mask = 0;
    out_sched.hr_mask = 0;
    out_sched.dom_mask = 0;
    out_sched.mon_mask = 0;
    out_sched.dow_mask = 0;
    out_sched.dow_last_mask = 0;
    out_sched.flags = 0;
    out_sched.dom_last_offset = 0;
    out_sched.dom_weekday_target = 0;
    out_sched.tz_minutes = tz_minutes;

    // Split whitespace into 6 fields
    int[6] f_start;
    int[6] f_len;
    int nf = 0;
    int idx = 0;
    while (expr[idx] != 0)
    {
        while (expr[idx] == ' ' || expr[idx] == '\t') idx++;
        if (expr[idx] == 0) break;
        if (nf >= 6) return ERR_FIELDS;
        int start = idx;
        while (expr[idx] != 0 && expr[idx] != ' ' && expr[idx] != '\t') idx++;
        f_start[nf] = start;
        f_len[nf] = idx - start;
        nf++;
    }
    if (nf != 6) return ERR_FIELDS;

    int rc;
    rc = parse_numeric_field(expr + f_start[0], f_len[0], 0, 59, 0, out_sched, &out_sched.sec_mask);
    if (rc != ERR_OK) return rc;
    rc = parse_numeric_field(expr + f_start[1], f_len[1], 0, 59, 1, out_sched, &out_sched.min_mask);
    if (rc != ERR_OK) return rc;
    rc = parse_numeric_field(expr + f_start[2], f_len[2], 0, 23, 2, out_sched, &out_sched.hr_mask);
    if (rc != ERR_OK) return rc;
    rc = parse_numeric_field(expr + f_start[3], f_len[3], 1, 31, 3, out_sched, &out_sched.dom_mask);
    if (rc != ERR_OK) return rc;
    rc = parse_numeric_field(expr + f_start[4], f_len[4], 1, 12, 4, out_sched, &out_sched.mon_mask);
    if (rc != ERR_OK) return rc;
    rc = parse_numeric_field(expr + f_start[5], f_len[5], 0, 6, 5, out_sched, &out_sched.dow_mask);
    if (rc != ERR_OK) return rc;

    return ERR_OK;
}

fn int next_set_bit(ulong mask, int min_v) @inline
{
    if (min_v >= 64) return -1;
    ulong shifted = mask >> min_v;
    if (shifted == 0) return -1;
    int tz = 0;
    while ((shifted & 1) == 0)
    {
        shifted >>= 1;
        tz++;
    }
    return min_v + tz;
}

fn bool day_matches(CronSchedule* s, int year, int month, int day)
{
    int dim = calendar::days_in_month(year, month);
    if (day < 1 || day > dim) return false;
    int dow = calendar::day_of_week(year, month, day);

    bool dom_spec = (s.flags & DOM_WILDCARD) == 0;
    bool dow_spec = (s.flags & DOW_WILDCARD) == 0;

    bool dom_hit = (s.dom_mask & ((ulong)1 << day)) != 0;
    if ((s.flags & DOM_LAST) != 0 && day == dim) dom_hit = true;
    if ((s.flags & DOM_LAST_OFF) != 0)
    {
        int target = dim + (int)s.dom_last_offset; // sign-extended ichar
        if (target >= 1 && day == target) dom_hit = true;
    }
    if ((s.flags & DOM_LAST_W) != 0 && day == calendar::last_weekday_dom(year, month)) dom_hit = true;
    if ((s.flags & DOM_NEAR_W) != 0 && day == calendar::nearest_weekday_dom(year, month, (int)s.dom_weekday_target)) dom_hit = true;

    bool dow_hit = (s.dow_mask & ((ulong)1 << dow)) != 0;
    if ((s.dow_last_mask & ((ulong)1 << dow)) != 0 && (day + 7 > dim)) dow_hit = true;
    int nth = (day - 1) / 7; // 0..4
    if (nth >= 0 && nth < 5 && (s.dow_nth_mask[nth] & ((ulong)1 << dow)) != 0) dow_hit = true;

    if (dom_spec && dow_spec) return dom_hit && dow_hit;
    if (dom_spec) return dom_hit;
    if (dow_spec) return dow_hit;
    return true;
}

fn FireResult next_fire(CronSchedule* s, long after_epoch) @noinline
{
    FireResult res;
    res.timestamp = 0;
    res.status = ERR_RANGE;

    if (s.sec_mask == 0 || s.min_mask == 0 || s.hr_mask == 0 || s.mon_mask == 0)
    {
        return res;
    }

    DateTime dt = calendar::epoch_to_datetime(after_epoch + 1, s.tz_minutes);
    int year = dt.year;
    int month = (int)dt.month;
    int day = (int)dt.day;
    int hour = (int)dt.hour;
    int minute = (int)dt.minute;
    int second = (int)dt.second;

    int max_year = year + 12;
    while (year <= max_year)
    {
        int nm = next_set_bit(s.mon_mask, month);
        if (nm < 0)
        {
            year++;
            month = 1;
            day = 1;
            hour = 0;
            minute = 0;
            second = 0;
            continue;
        }
        if (nm > month)
        {
            month = nm;
            day = 1;
            hour = 0;
            minute = 0;
            second = 0;
        }

        int dim = calendar::days_in_month(year, month);
        bool found_day = false;
        while (day <= dim)
        {
            if (day_matches(s, year, month, day))
            {
                found_day = true;
                break;
            }
            day++;
            hour = 0;
            minute = 0;
            second = 0;
        }
        if (!found_day)
        {
            month++;
            if (month > 12) { month = 1; year++; }
            day = 1;
            hour = 0;
            minute = 0;
            second = 0;
            continue;
        }

        int nh = next_set_bit(s.hr_mask, hour);
        if (nh < 0)
        {
            day++;
            hour = 0;
            minute = 0;
            second = 0;
            continue;
        }
        if (nh > hour)
        {
            hour = nh;
            minute = 0;
            second = 0;
        }

        int nmin = next_set_bit(s.min_mask, minute);
        if (nmin < 0)
        {
            hour++;
            minute = 0;
            second = 0;
            continue;
        }
        if (nmin > minute)
        {
            minute = nmin;
            second = 0;
        }

        int ns = next_set_bit(s.sec_mask, second);
        if (ns < 0)
        {
            minute++;
            second = 0;
            continue;
        }
        second = ns;

        DateTime out_dt;
        out_dt.year = year;
        out_dt.month = (ichar)month;
        out_dt.day = (ichar)day;
        out_dt.hour = (ichar)hour;
        out_dt.minute = (ichar)minute;
        out_dt.second = (ichar)second;
        out_dt.dow = 0;
        res.timestamp = calendar::datetime_to_epoch(&out_dt, s.tz_minutes);
        res.status = ERR_OK;
        return res;
    }

    return res;
}
