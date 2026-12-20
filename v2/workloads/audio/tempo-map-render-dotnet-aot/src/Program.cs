using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private const int TICKS_PER_QUARTER = 480;
    private const int MODULUS = 16777213;
    private static readonly int[] tempoTicks = new int[73];
    private static readonly int[] tempoValues = new int[73];
    private static readonly int[] eventTicks = new int[369];
    private static readonly int[] eventVoices = new int[369];

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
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
            for (int eventIndex = 0; eventIndex < 369; eventIndex++) {
                tick += 3 + (eventIndex * 17 + sequence * 13 + eventIndex / 21 * 31) % 71;
                eventTicks[eventIndex] = tick;
                eventVoices[eventIndex] = (eventIndex * 31 + sequence * 17) % 163;
            }

            // Stream the tempo changes and events in MIDI tick order. Carry the
            // sub-microsecond remainder across changes to prevent timing drift.
            int tempo = 0;
            int clockTick = 0;
            int micros = 0;
            int fraction = 0;
            for (int eventIndex = 0; eventIndex < 369; eventIndex++) {
                int target = eventTicks[eventIndex];
                while (tempo + 1 < 73 && tempoTicks[tempo + 1] <= target) {
                    int boundary = tempoTicks[tempo + 1];
                    int tempoDelta = (boundary - clockTick) * tempoValues[tempo] + fraction;
                    micros += tempoDelta / TICKS_PER_QUARTER;
                    fraction = tempoDelta % TICKS_PER_QUARTER;
                    clockTick = boundary;
                    tempo++;
                }
                int scaled = (target - clockTick) * tempoValues[tempo] + fraction;
                micros += scaled / TICKS_PER_QUARTER;
                fraction = scaled % TICKS_PER_QUARTER;
                clockTick = target;
                digest = (digest * 31 + micros % 100003 + 7 * eventVoices[eventIndex] + 13 * tempo + fraction) % MODULUS;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
