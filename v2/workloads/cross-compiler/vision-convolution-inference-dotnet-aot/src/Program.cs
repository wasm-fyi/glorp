using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
    private static readonly int[] pixels = new int[1728];
    private static readonly int[] weights = new int[162];
    private static readonly int[] features = new int[2904];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var image_id = 0;
      while (image_id < 24) {
        var pos = 0;
        while (pos < 1728) {
          var channel = pos % 3;
          var x = (pos / 3) % 24;
          var y = pos / 72;
          pixels[pos] = (x * 71 + y * 43 + (x / 7) * (y / 5) * 11 + image_id * 37 + channel * 53) % 127 - 63;
          pos = pos + 1;
        }
        pos = 0;
        while (pos < 162) {
          weights[pos] = (pos * 19 + image_id * 3 + (pos / 17) * 7) % 17 - 8;
          pos = pos + 1;
        }
        var y_2 = 0;
        while (y_2 < 22) {
          var x_2 = 0;
          while (x_2 < 22) {
            var output_channel = 0;
            while (output_channel < 6) {
              var sum = (output_channel * 71 + image_id * 31) % 256 - 128;
              var channel_2 = 0;
              while (channel_2 < 3) {
                if (channel_2 % 2 == output_channel % 2) {
                  var index = 0;
                  while (index < 9) {
                    var source_pos = (y_2 + index / 3) * 72 + (x_2 + index % 3) * 3 + channel_2;
                    var filter_pos = output_channel * 27 + channel_2 * 9 + index;
                    sum = sum + pixels[source_pos] * weights[filter_pos];
                    index = index + 1;
                  }
                }
                channel_2 = channel_2 + 1;
              }
              sum = sum / 16;
              if (sum < 0) {
                sum = 0;
              }
              if (sum > 255) {
                sum = 255;
              }
              features[(y_2 * 22 + x_2) * 6 + output_channel] = sum;
              output_channel = output_channel + 1;
            }
            x_2 = x_2 + 1;
          }
          y_2 = y_2 + 1;
        }
        y_2 = 0;
        while (y_2 < 22) {
          var x_3 = 0;
          while (x_3 < 22) {
            var channel_3 = 0;
            while (channel_3 < 6) {
              var p = (y_2 * 22 + x_3) * 6 + channel_3;
              var value = features[p];
              if (features[p + 6] > value) {
                value = features[p + 6];
              }
              if (features[p + 132] > value) {
                value = features[p + 132];
              }
              if (features[p + 138] > value) {
                value = features[p + 138];
              }
              digest = mix(digest, value);
              channel_3 = channel_3 + 1;
            }
            x_3 = x_3 + 2;
          }
          y_2 = y_2 + 2;
        }
        image_id = image_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
