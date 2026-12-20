using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] correction = new int[88];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int calibration = 0; calibration < (28); calibration++) {
            for (int temp = 0; temp < (8); temp++) {
                for (int effort = 0; effort < (11); effort++) {
                    correction[temp * 11 + effort] = (temp * 17 + effort * effort * 9 + calibration * 7) % 255 - 91;
                }
            }
            for (int observation = 0; observation < (3900); observation++) {
                var effort_coordinate = (observation * 137 + observation / 21 * 17) % 640;
                var temp_coordinate = (observation * 23 + calibration * 17 + observation / 17 * 3) % 448;
                var column = effort_coordinate / 64;
                var row = temp_coordinate / 64;
                var fx = effort_coordinate % 64;
                var fy = temp_coordinate % 64;
                var index = row * 11 + column;
                var low = correction[index] * (64 - fx) + correction[index + 1] * fx;
                var high = correction[index + 11] * (64 - fx) + correction[index + 12] * fx;
                var adjustment = (low * (64 - fy) + high * fy) / 4096;
                var nominal = effort_coordinate * 21 / 64 + 47;
                digest = (digest * 31 + nominal + adjustment + 111) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
