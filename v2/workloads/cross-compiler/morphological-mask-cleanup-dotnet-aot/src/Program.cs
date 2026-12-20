using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Removes speckle and bridges small gaps in binary coverage masks with alternating cross stencils.
    private static readonly int[] coverage_mask = new int[4096];
    private static readonly int[] pending_mask = new int[4096];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var frame = 0;
      while (frame < 25) {
        var pixel = 0;
        while (pixel < 4096) {
          var x = pixel % 64;
          var y = pixel / 64;
          var footprint = ((x / 9) * (y / 7) + frame * (y / 11) + x * 3 + y * 5) % 47;
          var assigned = 0;
          if (footprint < 18 || ((x + y + frame) % 16 < 10 && (x + 3 * y + frame) % 37 < 25)) {
            assigned = 1;
          }
          if ((x * 13 + y * 19 + frame * 17) % 61 < 4) {
            assigned = 1 - assigned;
          }
          coverage_mask[pixel] = assigned;
          pixel = pixel + 1;
        }
        var phase = 0;
        while (phase < 4) {
          pixel = 0;
          while (pixel < 4096) {
            var count = coverage_mask[pixel];
            if (pixel % 64 > 0) {
              count = count + coverage_mask[pixel - 1];
            }
            if (pixel % 64 < 63) {
              count = count + coverage_mask[pixel + 1];
            }
            if (pixel >= 64) {
              count = count + coverage_mask[pixel - 64];
            }
            if (pixel < 4032) {
              count = count + coverage_mask[pixel + 64];
            }
            var assigned_2 = 0;
            if (phase == 0 || phase == 3) {
              if (count == 5) {
                assigned_2 = 1;
              }
            } else {
              if (count > 0) {
                assigned_2 = 1;
              }
            }
            pending_mask[pixel] = assigned_2;
            pixel = pixel + 1;
          }
          pixel = 0;
          while (pixel < 4096) {
            coverage_mask[pixel] = pending_mask[pixel];
            pixel = pixel + 1;
          }
          phase = phase + 1;
        }
        var y_2 = 0;
        while (y_2 < 64) {
          var x_2 = 0;
          var runs = 0;
          var prev = 0;
          var pixels = 0;
          while (x_2 < 64) {
            var value = coverage_mask[y_2 * 64 + x_2];
            if (value > prev) {
              runs = runs + 1;
            }
            pixels = pixels + value;
            prev = value;
            x_2 = x_2 + 1;
          }
          digest = mix(digest, 65 * runs + pixels);
          y_2 = y_2 + 1;
        }
        frame = frame + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
