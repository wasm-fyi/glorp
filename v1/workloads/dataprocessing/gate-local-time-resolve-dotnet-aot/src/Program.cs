using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] local_minute = new int[419];


    private static int utc_offset(int utc, int spring, int autumn) {
        return ((utc >= spring && utc < autumn) ? (-240) : (-300));
    }

    private static int resolve(int wall, int spring, int autumn, bool take_later) {
        var standard = wall + 300;
        var daylight = wall + 240;
        var standard_ok = standard + utc_offset(standard, spring, autumn) == wall;
        var daylight_ok = daylight + utc_offset(daylight, spring, autumn) == wall;
        if (standard_ok && (!daylight_ok || take_later)) {
            return standard;
        }
        if (daylight_ok) {
            return daylight;
        }
        return -1;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int airport = 0; airport < (31); airport++) {
            var spring = (65 + airport % 8) * 1440 + 420;
            var autumn = (302 + airport % 6) * 1440 + 360;
            for (int season = 0; season < (2); season++) {
                var transition = ((season == 0) ? (spring - 300) : (autumn - 300));
                for (int slot = 0; slot < (419); slot++) {
                    var delta = (slot * 119 + slot / 37 * 31 + airport * 9) % 3201 - 1600;
                    local_minute[slot] = transition + delta;
                }
                for (int row = 0; row < (419); row++) {
                    var time = resolve(local_minute[row], spring, autumn, row % 3 == 0);
                    var contribution = ((time < 0) ? (19) : (time % 1440 + 73));
                    digest = (digest * 31 + contribution * 3 + row % 17) % 16777213;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
