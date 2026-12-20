using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
    private static readonly int[] timestamps = new int[192];
    private static readonly int[] positions = new int[192];
    private static readonly int[] tangent = new int[192];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var shaft = 0;
      while (shaft < 36) {
        var tick = 0;
        var value = 2048;
        var point = 0;
        while (point < 192) {
          tick = tick + 4 + (point * 41 + shaft * 29 + (point / 17) * 11) % 17;
          var speed = (point * 17 + shaft * 31 + (point / 23) * 7) % 71 - 30;
          value = value + speed;
          timestamps[point] = tick;
          positions[point] = value;
          tangent[point] = 0;
          point = point + 1;
        }
        point = 1;
        while (point < 191) {
          var left = positions[point] - positions[point - 1];
          var right = positions[point + 1] - positions[point];
          if (left * right > 0) {
            var dtl = timestamps[point] - timestamps[point - 1];
            var dtr = timestamps[point + 1] - timestamps[point];
            tangent[point] = (left + right) * 64 / (dtl + dtr);
            var low = left * 64 / dtl;
            var high = right * 64 / dtr;
            if (low < 0) {
              low = 0 - low;
            }
            if (high < 0) {
              high = 0 - high;
            }
            if (high < low) {
              low = high;
            }
            if (tangent[point] > 2 * low) {
              tangent[point] = 2 * low;
            }
            if (tangent[point] < 0 - 2 * low) {
              tangent[point] = 0 - 2 * low;
            }
          }
          point = point + 1;
        }
        var span = 0;
        var filtered = positions[0];
        var previous = positions[0];
        var last_slope = 0;
        tick = timestamps[0];
        while (tick < timestamps[191]) {
          while (timestamps[span + 1] <= tick) {
            span = span + 1;
          }
          var interval = timestamps[span + 1] - timestamps[span];
          var offset = (tick - timestamps[span]) * 64 / interval;
          var t2 = offset * offset / 64;
          var t3 = t2 * offset / 64;
          var a = 2 * t3 - 3 * t2 + 64;
          var b = t3 - 2 * t2 + offset;
          var c = 3 * t2 - 2 * t3;
          var d = t3 - t2;
          var left_slope = tangent[span] * interval / 64;
          var right_slope = tangent[span + 1] * interval / 64;
          value = (a * positions[span] + b * left_slope + c * positions[span + 1] + d * right_slope) / 64;
          filtered = (3 * filtered + value) / 4;
          var slope = filtered - previous;
          var acceleration = slope - last_slope;
          digest = mix(digest, 8192 + filtered * 2 + acceleration);
          previous = filtered;
          last_slope = slope;
          tick = tick + 3;
        }
        shaft = shaft + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
