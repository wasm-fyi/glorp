using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
    private static readonly int[] input = new int[4096];
    private static readonly int[] output = new int[4096];
    private static readonly int[] tokens = new int[8192];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var batch = 0;
      while (batch < 10) {
        var i = 0;
        while (i < 4096) {
          var channel = (i / 19) % 6;
          input[i] = ((i % 19) * 59 + channel * 41 + batch) % 251;
          if (i % 277 < 11) {
            input[i] = (i * 199 + batch * 143) % 251;
          }
          i = i + 1;
        }
        i = 0;
        var used = 0;
        while (i < 4096) {
          var best = 3;
          var offset = 0;
          var distance = 1;
          while (distance <= 256 && distance <= i) {
            if (input[i - distance] == input[i]) {
              var length = 1;
              while (length < 31 && i + length < 4096 && input[i + length - distance] == input[i + length]) {
                length = length + 1;
              }
              if (length > best) {
                best = length;
                offset = distance;
              }
            }
            distance = distance + 1;
          }
          if (offset == 0) {
            tokens[used] = input[i];
            used = used + 1;
            i = i + 1;
          } else {
            tokens[used] = 256 + best;
            tokens[used + 1] = offset;
            used = used + 2;
            i = i + best;
          }
        }
        var pos = 0;
        i = 0;
        while (i < used) {
          var token = tokens[i];
          digest = mix(digest, token);
          i = i + 1;
          if (token < 256) {
            output[pos] = token;
            pos = pos + 1;
          } else {
            var distance_2 = tokens[i];
            digest = mix(digest, distance_2);
            i = i + 1;
            var left = token - 256;
            while (left > 0) {
              output[pos] = output[pos - distance_2];
              pos = pos + 1;
              left = left - 1;
            }
          }
        }
        if (pos != 4096) {
          return -1;
        }
        i = 0;
        while (i < pos) {
          if (output[i] != input[i]) {
            return -1;
          }
          digest = mix(digest, output[i]);
          i = i + 1;
        }
        batch = batch + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
