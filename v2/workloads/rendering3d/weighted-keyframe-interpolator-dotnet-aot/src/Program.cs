using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] position = new int[102];
    private static readonly int[] tangent = new int[102];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int clip = 0; clip < (43); clip++) {
            for (int track = 0; track < (6); track++) {
                for (int key = 0; key < (17); key++) {
                    var i = track * 17 + key;
                    position[i] = (key * 43 + clip * 17 + track * 51 + key / 3 * 29) % 271 - 130;
                    tangent[i] = (key * 11 + track * 13 + clip * 17) % 57 - 28;
                }
            }
            for (int frame = 0; frame < (704); frame++) {
                var elapsed = frame * 11 % 704;
                var key = elapsed / 44;
                var t = elapsed % 44;
                var a = t * t * (2 * t - 3 * 44) + 44 * 44 * 44;
                var b = t * (t - 44) * (t - 44);
                var c = t * t * (3 * 44 - 2 * t);
                var d = t * t * (t - 44);
                for (int track = 0; track < (6); track++) {
                    var index = track * 17 + key;
                    var value = (a * position[index] + b * tangent[index] +
                        c * position[index + 1] + d * tangent[index + 1]) / (44 * 44 * 44);
                    digest = (digest * 31 + value + 184 + 11 * track) % 16777213;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
