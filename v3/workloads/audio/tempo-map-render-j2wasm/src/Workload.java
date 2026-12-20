public final class Workload {
    private static final int TICKS_PER_QUARTER = 480;
    private static final int MODULUS = 16777213;
    private static final int[] tempoTicks = new int[73];
    private static final int[] tempoValues = new int[73];
    private static final int[] eventTicks = new int[369];
    private static final int[] eventVoices = new int[369];

    public static int benchmark() {
        int digest = 17;
        for (int sequence = 0; sequence < 29; sequence++) {
            tempoTicks[0] = 0;
            for (int ratio = 0; ratio < 73; ratio++) {
                if (ratio > 0) {
                    tempoTicks[ratio] = tempoTicks[ratio - 1] + 41 + (ratio * 151 + sequence * 37) % 487;
                }
                tempoValues[ratio] = 240000 + (ratio * 6713 + sequence * 11807) % 700000;
            }
            int tick = 0;
            for (int event = 0; event < 369; event++) {
                tick += 3 + (event * 17 + sequence * 13 + event / 21 * 31) % 71;
                eventTicks[event] = tick;
                eventVoices[event] = (event * 31 + sequence * 17) % 163;
            }

            // Stream the tempo changes and events in MIDI tick order. Carry the
            // sub-microsecond remainder across changes to prevent timing drift.
            int tempo = 0;
            int clockTick = 0;
            int micros = 0;
            int fraction = 0;
            for (int event = 0; event < 369; event++) {
                int target = eventTicks[event];
                while (tempo + 1 < 73 && tempoTicks[tempo + 1] <= target) {
                    int boundary = tempoTicks[tempo + 1];
                    int scaled = (boundary - clockTick) * tempoValues[tempo] + fraction;
                    micros += scaled / TICKS_PER_QUARTER;
                    fraction = scaled % TICKS_PER_QUARTER;
                    clockTick = boundary;
                    tempo++;
                }
                int scaled = (target - clockTick) * tempoValues[tempo] + fraction;
                micros += scaled / TICKS_PER_QUARTER;
                fraction = scaled % TICKS_PER_QUARTER;
                clockTick = target;
                digest = (digest * 31 + micros % 100003 + 7 * eventVoices[event] + 13 * tempo + fraction) % MODULUS;
            }
        }
        return digest;
    }
}
