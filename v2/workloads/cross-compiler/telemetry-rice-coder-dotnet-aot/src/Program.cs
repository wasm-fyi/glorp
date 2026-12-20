using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
    private static readonly int[] readings = new int[1536];
    private static readonly int[] residuals = new int[1536];
    private static readonly int[] packet = new int[32768];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var record_id = 0;
      while (record_id < 24) {
        var offset = 0;
        var previous = 1024;
        var i = 0;
        while (i < 1536) {
          var sample = 960 + (i / 48) * 7 + (i % 48) * (1 + (record_id + i / 193) % 5);
          sample = sample + (i * 11 + record_id * 31) % (3 + (i / 128) % 17);
          var delta = sample - previous;
          var code = 2 * delta;
          if (delta < 0) {
            code = 0 - 2 * delta - 1;
          }
          readings[i] = sample;
          residuals[i] = code;
          previous = sample;
          i = i + 1;
        }
        var fixture_base = 0;
        while (fixture_base < 1536) {
          var sum = 0;
          i = fixture_base;
          while (i < fixture_base + 48) {
            sum = sum + residuals[i];
            i = i + 1;
          }
          var divisor = 1;
          while (divisor * 96 < sum) {
            divisor = divisor * 2;
          }
          packet[offset] = divisor;
          offset = offset + 1;
          i = fixture_base;
          while (i < fixture_base + 48) {
            var code_2 = residuals[i];
            var prefix = code_2 / divisor;
            while (prefix > 0) {
              packet[offset] = 0;
              offset = offset + 1;
              prefix = prefix - 1;
            }
            packet[offset] = 1;
            offset = offset + 1;
            var remain = code_2 % divisor;
            var weight = 1;
            while (weight < divisor) {
              packet[offset] = (remain / weight) % 2;
              offset = offset + 1;
              weight = weight * 2;
            }
            i = i + 1;
          }
          fixture_base = fixture_base + 48;
        }
        digest = mix(digest, offset);
        previous = 1024;
        offset = 0;
        fixture_base = 0;
        while (fixture_base < 1536) {
          var divisor_2 = packet[offset];
          offset = offset + 1;
          i = fixture_base;
          while (i < fixture_base + 48) {
            var code_3 = 0;
            while (packet[offset] == 0) {
              code_3 = code_3 + divisor_2;
              offset = offset + 1;
            }
            offset = offset + 1;
            var weight_2 = 1;
            while (weight_2 < divisor_2) {
              code_3 = code_3 + weight_2 * packet[offset];
              offset = offset + 1;
              weight_2 = weight_2 * 2;
            }
            var delta_2 = code_3 / 2;
            if (code_3 % 2 > 0) {
              delta_2 = 0 - delta_2 - 1;
            }
            previous = previous + delta_2;
            digest = mix(digest, previous + readings[i]);
            i = i + 1;
          }
          fixture_base = fixture_base + 48;
        }
        record_id = record_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
