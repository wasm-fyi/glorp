using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
    private static readonly int[] window = new int[128];
    private static readonly int[] histogram = new int[256];
    private static readonly int[] buckets = new int[16];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var channel = 0;
      while (channel < 28) {
        var value = 0;
        while (value < 256) {
          histogram[value] = 0;
          value = value + 1;
        }
        var group = 0;
        while (group < 16) {
          buckets[group] = 0;
          group = group + 1;
        }
        var sample = 0;
        var corrected = 0;
        while (sample < 4096) {
          var center = 80 + ((sample / 17) * 19 + channel * 17) % 95;
          var reading = center + (sample * 97 + channel * 73) % 37 - 18;
          if ((sample * 53 + channel * 47 + (sample / 13) * 19) % 83 < 6) {
            reading = (sample * 97 + channel * 19) % 256;
          }
          var cursor = sample % 128;
          var count = sample + 1;
          if (sample >= 128) {
            var dropped = window[cursor];
            histogram[dropped] = histogram[dropped] - 1;
            group = dropped / 16;
            buckets[group] = buckets[group] - 1;
            count = 128;
          }
          window[cursor] = reading;
          histogram[reading] = histogram[reading] + 1;
          group = reading / 16;
          buckets[group] = buckets[group] + 1;
          var rank = (count + 1) / 2;
          group = 0;
          while (rank > buckets[group]) {
            rank = rank - buckets[group];
            group = group + 1;
          }
          var median = 16 * group;
          while (rank > histogram[median]) {
            rank = rank - histogram[median];
            median = median + 1;
          }
          var diff = reading - median;
          if (diff < 0) {
            diff = 0 - diff;
          }
          if (diff > 43 + channel % 11) {
            corrected = corrected + 1;
            reading = median;
          }
          digest = mix(digest, reading);
          sample = sample + 1;
        }
        digest = mix(digest, corrected);
        channel = channel + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
