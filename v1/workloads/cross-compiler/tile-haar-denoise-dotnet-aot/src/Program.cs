using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
    private static readonly int[] image = new int[4096];
    private static readonly int[] lifting = new int[64];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var tile = 0;
      while (tile < 28) {
        var pos = 0;
        while (pos < 4096) {
          var y = pos / 64;
          var x = pos % 64;
          image[pos] = (x * 13 + y * 17 + (x / 9) * (y / 13) * 71 + tile * 19) % 257 + (x * y * 31 + tile) % 23;
          pos = pos + 1;
        }
        var span = 64;
        while (span > 8) {
          var axis = 0;
          while (axis < 2) {
            var scan = 0;
            while (scan < span) {
              var starting = scan * 64;
              var stride = 1;
              if (axis == 1) {
                starting = scan;
                stride = 64;
              }
              var pair = 0;
              var half = span / 2;
              while (pair < half) {
                var p = starting + pair * 2 * stride;
                var a = image[p];
                var d = image[p + stride] - a;
                lifting[pair] = a + d / 2;
                lifting[pair + half] = d;
                pair = pair + 1;
              }
              var pixel = 0;
              while (pixel < span) {
                image[starting + pixel * stride] = lifting[pixel];
                pixel = pixel + 1;
              }
              scan = scan + 1;
            }
            axis = axis + 1;
          }
          span = span / 2;
        }
        pos = 0;
        while (pos < 4096) {
          if (pos / 64 >= 8 || pos % 64 >= 8) {
            var detail = image[pos];
            if (detail > -13 && detail < 13) {
              image[pos] = 0;
            }
          }
          pos = pos + 1;
        }
        span = 16;
        while (span <= 64) {
          var axis = 0;
          while (axis < 2) {
            var scan = 0;
            while (scan < span) {
              var starting = scan;
              var stride = 64;
              if (axis == 1) {
                starting = scan * 64;
                stride = 1;
              }
              var pair = 0;
              var half = span / 2;
              while (pair < half) {
                var avg = image[starting + pair * stride];
                var d = image[starting + (pair + half) * stride];
                var a = avg - d / 2;
                lifting[2 * pair] = a;
                lifting[2 * pair + 1] = a + d;
                pair = pair + 1;
              }
              var pixel = 0;
              while (pixel < span) {
                image[starting + pixel * stride] = lifting[pixel];
                pixel = pixel + 1;
              }
              scan = scan + 1;
            }
            axis = axis + 1;
          }
          span = span * 2;
        }
        pos = 0;
        while (pos < 4096) {
          digest = mix(digest, image[pos] + 1024);
          pos = pos + 1;
        }
        tile = tile + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
