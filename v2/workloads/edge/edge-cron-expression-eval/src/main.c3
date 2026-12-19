module main;
import calendar;
import cron;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

struct CronCase
{
    char* expr;
    short tz_min;
    long start_epoch;
    int count;
    int expect_err;
}

fn ulong benchmark() @export("benchmark")
{
    ulong h = 14695981039346656037;

    CronCase[24] cases;
    cases[0]  = { "*/5 * * * * *",           0,    1709164790, 16, cron::ERR_OK }; // 2024-02-28 23:59:50Z -> leap day
    cases[1]  = { "0 */15 9-17 * * MON-FRI", -300, 1704067200, 16, cron::ERR_OK }; // NYC EST business hours
    cases[2]  = { "0 0 23 L * *",            0,    1704067200, 14, cron::ERR_OK }; // Last day of each month in 2024
    cases[3]  = { "0 30 8 15W * ?",          60,   1704067200, 12, cron::ERR_OK }; // Nearest weekday to 15th (CET)
    cases[4]  = { "0 0 0 LW * ?",            330,  1704067200, 12, cron::ERR_OK }; // Last weekday of month (IST +5:30)
    cases[5]  = { "0 0 12 ? * 5L",           540,  1704067200, 12, cron::ERR_OK }; // Last Friday of month (JST +9:00)
    cases[6]  = { "0 15 10 ? * MON#2",       -480, 1704067200, 12, cron::ERR_OK }; // 2nd Monday of month (PST -8:00)
    cases[7]  = { "0 0 0 29 2 *",            0,    1704067200, 3,  cron::ERR_OK }; // Leap day Feb 29 (2024, 2028, 2032)
    cases[8]  = { "0 0 0 29 2 *",            0,    4070908800, 2,  cron::ERR_OK }; // Century 2099->2100 skipped -> 2104
    cases[9]  = { "0 0 0 L-3 * ?",           0,    1706745600, 12, cron::ERR_OK }; // 3 days before month end
    cases[10] = { "10,20,45 5/10 0,12 * * *", 0,   1735689590, 16, cron::ERR_OK }; // Year boundary 2024->2025
    cases[11] = { "0 0 6 1 JAN,APR,JUL,OCT *", 120, 1704067200, 12, cron::ERR_OK }; // Quarterly UTC+2
    cases[12] = { "0 45 23 * * SUN,SAT",     -240, 1704067200, 16, cron::ERR_OK }; // Weekend late UTC-4
    cases[13] = { "*/12 */7 1-5,18-22 * * *", 0,   1719792000, 16, cron::ERR_OK }; // Dual hour ranges
    cases[14] = { "30 0 0 1 1 1",            0,    1704067200, 2,  cron::ERR_OK }; // Both DOM=1 and DOW=Mon (AND rule)
    cases[15] = { "0 0 14 ? 3-6/2 FRI#3",    -360, 1704067200, 8,  cron::ERR_OK }; // 3rd Friday in Mar & May
    cases[16] = { "0 0 4 1W * ?",            0,    1704067200, 12, cron::ERR_OK }; // 1st weekday of month (Saturday 1st -> Monday 3rd)
    cases[17] = { "59 59 23 31 12 *",        0,    1704067200, 6,  cron::ERR_OK }; // New Year's Eve exact second
    cases[18] = { "0 0 0 * * 7",             0,    1704067200, 10, cron::ERR_OK }; // Sunday alias 7
    cases[19] = { "0 0 12 31 4 *",           0,    1704067200, 2,  cron::ERR_RANGE }; // April 31 never matches
    cases[20] = { "0 0 * * *",               0,    1704067200, 1,  cron::ERR_FIELDS }; // Missing 6th field
    cases[21] = { "60 0 0 * * *",            0,    1704067200, 1,  cron::ERR_RANGE }; // Invalid second 60
    cases[22] = { "0 0 0 1 XYZ *",           0,    1704067200, 1,  cron::ERR_SYNTAX }; // Unknown month name
    cases[23] = { "0 0 0 L-0 * *",           0,    1704067200, 1,  cron::ERR_RANGE }; // Invalid L-0

    CronSchedule sched;
    for (int i = 0; i < 24; i++)
    {
        int rc = cron::compile_cron(cases[i].expr, cases[i].tz_min, &sched);
        h = fnv1a_u64(h, (ulong)(uint)rc);
        if (rc != cron::ERR_OK)
        {
            if (rc != cases[i].expect_err) return 0xDEAD1000 | (ulong)i;
            continue;
        }
        long cursor = cases[i].start_epoch;
        for (int k = 0; k < cases[i].count; k++)
        {
            FireResult fr = cron::next_fire(&sched, cursor);
            h = fnv1a_u64(h, (ulong)(uint)fr.status);
            if (fr.status != cron::ERR_OK)
            {
                if (fr.status != cases[i].expect_err) return 0xDEAD2000 | (ulong)i;
                break;
            }
            if (fr.timestamp <= cursor) return 0xDEAD3000 | (ulong)i;
            h = fnv1a_u64(h, (ulong)fr.timestamp);
            cursor = fr.timestamp;
        }
    }

    return h;
}
