import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Runs a quantized vision layer with grouped convolution, bias, activation and spatial max pooling.
  private static final int[] pixels = new int[1728];
  private static final int[] weights = new int[162];
  private static final int[] features = new int[2904];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int image_id = 0;
    while (image_id < 24) {
      int pos = 0;
      while (pos < 1728) {
        int channel = pos % 3;
        int x = (pos / 3) % 24;
        int y = pos / 72;
        pixels[pos] = (x * 71 + y * 43 + (x / 7) * (y / 5) * 11 + image_id * 37 + channel * 53) % 127 - 63;
        pos = pos + 1;
      }
      pos = 0;
      while (pos < 162) {
        weights[pos] = (pos * 19 + image_id * 3 + (pos / 17) * 7) % 17 - 8;
        pos = pos + 1;
      }
      int y = 0;
      while (y < 22) {
        int x = 0;
        while (x < 22) {
          int output_channel = 0;
          while (output_channel < 6) {
            int sum = (output_channel * 71 + image_id * 31) % 256 - 128;
            int channel = 0;
            while (channel < 3) {
              if (channel % 2 == output_channel % 2) {
                int index = 0;
                while (index < 9) {
                  int source_pos = (y + index / 3) * 72 + (x + index % 3) * 3 + channel;
                  int filter_pos = output_channel * 27 + channel * 9 + index;
                  sum = sum + pixels[source_pos] * weights[filter_pos];
                  index = index + 1;
                }
              }
              channel = channel + 1;
            }
            sum = sum / 16;
            if (sum < 0) {
              sum = 0;
            }
            if (sum > 255) {
              sum = 255;
            }
            features[(y * 22 + x) * 6 + output_channel] = sum;
            output_channel = output_channel + 1;
          }
          x = x + 1;
        }
        y = y + 1;
      }
      y = 0;
      while (y < 22) {
        int x = 0;
        while (x < 22) {
          int channel = 0;
          while (channel < 6) {
            int p = (y * 22 + x) * 6 + channel;
            int value = features[p];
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
            channel = channel + 1;
          }
          x = x + 2;
        }
        y = y + 2;
      }
      image_id = image_id + 1;
    }
    return digest;
  }
}
