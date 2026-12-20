using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
    private static readonly int[] signal_block = new int[4128];
    private static readonly int[] filter_tap = new int[32];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var track = 0;
      while (track < 30) {
        var slot = 0;
        while (slot < 32) {
          var distance = slot;
          if (slot >= 16) {
            distance = 31 - slot;
          }
          var coefficient = distance * (distance + 1);
          if (distance % 6 < 3 && distance < 12) {
            coefficient = 0 - coefficient;
          }
          filter_tap[slot] = coefficient;
          signal_block[slot] = 0;
          slot = slot + 1;
        }
        var i = 0;
        while (i < 4096) {
          var phase = (i * (31 + track % 11)) % 1024;
          if (phase >= 512) {
            phase = 1023 - phase;
          }
          var overtone = (i * (47 + track % 13) + (i / 79) * 17) % 576;
          if (overtone >= 288) {
            overtone = 575 - overtone;
          }
          signal_block[i + 32] = (phase - 256) * 31 + (overtone - 144) * 13 + (i * 157 + track * 13) % 89;
          i = i + 1;
        }
        var current = 0;
        while (current < 4096) {
          var phase = 0;
          var filtered = 0;
          while (phase < 4) {
            slot = phase;
            var partial = 0;
            while (slot < 32) {
              partial = partial + filter_tap[slot] * signal_block[current + 32 - slot];
              slot = slot + 4;
            }
            filtered = filtered + partial;
            phase = phase + 1;
          }
          var sample = filtered / 256;
          if (sample > 16000) {
            var excess = sample - 16000;
            sample = 16000 + excess / 4;
          } else if (sample < -16000) {
            var excess = sample + 16000;
            sample = -16000 + excess / 4;
          }
          digest = mix(digest, sample + 65536);
          current = current + 4;
        }
        track = track + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
