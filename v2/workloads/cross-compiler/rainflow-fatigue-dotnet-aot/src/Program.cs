using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
    private static readonly int[] extrema = new int[3072];
    private static readonly int[] cycle_histogram = new int[144];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var sensor = 0;
      while (sensor < 32) {
        var bucket = 0;
        while (bucket < 144) {
          cycle_histogram[bucket] = 0;
          bucket = bucket + 1;
        }
        var count = 0;
        var direction = 0;
        var prev = 0;
        var sample = 0;
        while (sample < 3072) {
          var phase = (sample * (3 + sensor % 5)) % 190;
          if (phase > 95) {
            phase = 190 - phase;
          }
          var reading = 768 + phase * (5 + (sample / 317) % 5) + (sample * 19 + sensor * 71) % 143;
          var following = 0;
          if (reading > prev) {
            following = 1;
          } else if (reading < prev) {
            following = 2;
          }
          var reversal = 0;
          if (sample == 0) {
            reversal = 1;
            following = 0;
            prev = reading;
          } else if (direction != 0 && following != 0 && direction != following) {
            reversal = 1;
          }
          if (reversal > 0) {
            extrema[count] = prev;
            count = count + 1;
            var more = 1;
            while (count >= 4 && more > 0) {
              var left = extrema[count - 3] - extrema[count - 4];
              var middle = extrema[count - 2] - extrema[count - 3];
              var right = extrema[count - 1] - extrema[count - 2];
              if (left < 0) {
                left = 0 - left;
              }
              if (middle < 0) {
                middle = 0 - middle;
              }
              if (right < 0) {
                right = 0 - right;
              }
              if (middle <= left && middle <= right) {
                bucket = middle / 8;
                cycle_histogram[bucket] = cycle_histogram[bucket] + 2;
                extrema[count - 3] = extrema[count - 1];
                count = count - 2;
              } else {
                more = 0;
              }
            }
          }
          if (following > 0) {
            direction = following;
          }
          prev = reading;
          sample = sample + 1;
        }
        if (prev != extrema[count - 1]) {
          extrema[count] = prev;
          count = count + 1;
        }
        var i = 1;
        while (i < count) {
          var partial = extrema[i] - extrema[i - 1];
          if (partial < 0) {
            partial = 0 - partial;
          }
          bucket = partial / 8;
          cycle_histogram[bucket] = cycle_histogram[bucket] + 1;
          i = i + 1;
        }
        bucket = 0;
        while (bucket < 144) {
          digest = mix(digest, cycle_histogram[bucket]);
          bucket = bucket + 1;
        }
        sensor = sensor + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
