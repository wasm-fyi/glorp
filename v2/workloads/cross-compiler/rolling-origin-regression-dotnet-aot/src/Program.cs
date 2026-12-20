using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
    private static readonly int[] past_input = new int[89];
    private static readonly int[] past_output = new int[89];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var channel = 0;
      while (channel < 32) {
        var n = 0;
        var slot = 0;
        var sx = 0;
        var sy = 0;
        var sxx = 0;
        var sxy = 0;
        var t = 0;
        while (t < 8192) {
          var input_value = (t * 37 + channel * 13 + (t / 41) * 17) % 128;
          var response = 160 + input_value * (4 + (t / 641 + channel) % 5) + (t * 113 + channel * 31) % 61;
          if (n > 4) {
            var variance = n * sxx - sx * sx;
            var covariance = n * sxy - sx * sy;
            var slope = 0;
            if (variance > 0) {
              slope = (4 * covariance) / variance;
            }
            var center = sy / n;
            var origin = sx / n;
            var forecast = center + (slope * (input_value - origin)) / 4;
            var deviation = response - forecast;
            if (deviation < 0) {
              deviation = 0 - deviation;
            }
            digest = mix(digest, deviation * 31 + 4 * forecast + 8192);
          }
          if (n == 89) {
            var old_x = past_input[slot];
            var old_y = past_output[slot];
            sx = sx - old_x;
            sy = sy - old_y;
            sxx = sxx - old_x * old_x;
            sxy = sxy - old_x * old_y;
          } else {
            n = n + 1;
          }
          past_input[slot] = input_value;
          past_output[slot] = response;
          sx = sx + input_value;
          sy = sy + response;
          sxx = sxx + input_value * input_value;
          sxy = sxy + input_value * response;
          slot = (slot + 1) % 89;
          t = t + 1;
        }
        channel = channel + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
