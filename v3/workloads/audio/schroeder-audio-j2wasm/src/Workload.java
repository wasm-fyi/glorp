public final class Workload {
    private static final int[] long_delay = new int[389];
    private static final int[] short_delay = new int[233];
    private static final int[] diffusion = new int[71];


    public static int benchmark() {
        var digest = 17;
        for (int mix = 0; mix < (19); mix++) {
            for (int i = 0; i < (389); i++) {
                long_delay[i] = 0;
            }
            for (int i = 0; i < (233); i++) {
                short_delay[i] = 0;
            }
            for (int i = 0; i < (71); i++) {
                diffusion[i] = 0;
            }
            for (int sample = 0; sample < (4900); sample++) {
                var phase = (sample * (19 + mix) + sample / 32 * 11) % 511;
                var signal = (phase - 255) * 9;
                if (sample % 317 < 3) {
                    signal += 3390;
                }
                var first = sample % 389;
                var second = sample % 233;
                var third = sample % 71;
                var delayed_a = long_delay[first];
                var delayed_b = short_delay[second];
                var delayed_c = diffusion[third];
                long_delay[first] = signal + delayed_a * (23 + mix) / 64;
                short_delay[second] = signal + delayed_b * (37 - mix) / 64;
                var comb = (delayed_a + delayed_b) / 2;
                diffusion[third] = comb + delayed_c * 17 / 32;
                var wet = delayed_c - comb * 17 / 32;
                var digital = (signal * 3 + wet * 5) / 8;
                if (sample % 11 == 0) {
                    digest = (digest * 31 + digital + 16000) % 16777213;
                }
            }
        }
        return digest;
    }
}
