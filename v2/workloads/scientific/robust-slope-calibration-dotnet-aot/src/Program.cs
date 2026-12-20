using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] readings = new int[49];
    private static readonly int[] votes = new int[401];
    private static readonly int[] intercepts = new int[49];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int unit = 0; unit < (119); unit++) {
            for (int index = 0; index < (401); index++) {
                votes[index] = 0;
            }
            for (int reading = 0; reading < (49); reading++) {
                var trim = (((reading * 7 + unit) % 41 < 6) ? (91 + unit % 17) : (0));
                readings[reading] = 71 + (unit + 9) % 44 + reading * (9 + unit % 53) / 8 + (reading * 31 + unit * 19) % 23 - 11 + trim;
            }
            var population = 0;
            for (int left = 0; left < (49); left++) {
                for (int right = left + 1; right < (49); right++) {
                    var distance = right - left;
                    if (distance < 4) {
                        continue;
                    }
                    var slope = 8 * (readings[right] - readings[left]) / distance;
                    var limited = ((slope < -200) ? (-200) : (((slope > 200) ? (200) : (slope))));
                    votes[limited + 200]++;
                    population++;
                }
            }
            var median = (population + 1) / 2;
            var rank = 0;
            var fitted = 0;
            for (int slot = 0; slot < (401); slot++) {
                rank += votes[slot];
                if (rank >= median) {
                    fitted = slot - 200;
                    break;
                }
            }
            for (int i = 0; i < (49); i++) {
                var estimate = readings[i] - fitted * i / 8;
                var place = i;
                while (place > 0 && intercepts[place - 1] > estimate) {
                    intercepts[place] = intercepts[place - 1];
                    place--;
                }
                intercepts[place] = estimate;
            }
            var offset = intercepts[24];
            var residual = 0;
            for (int i = 0; i < (49); i++) {
                var error = readings[i] - offset - fitted * i / 8;
                residual += ((error < 0) ? (-error) : (error));
            }
            digest = (digest * 31 + 11 * (fitted + 200) + 17 * (offset + 1000) + residual) % 16777213;
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
