import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
  private static final int[] input_values = new int[2048];
  private static final int[] full_width = new int[33];
  private static final int[] packed_bytes = new int[4096];
  private static final int[] patches = new int[2048];
  private static final int[] patch_signatures = new int[2048];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int page = 0;
    while (page < 32) {
      int pos = 0;
      while (pos < 2048) {
        int value = (pos * 73 + page * 97 + (pos / 31) * 191) % (31 + 29 * ((pos / 128 + page) % 13));
        if ((pos * 31 + page * 13) % 97 < 4) {
          value = value + 5300 + (pos * 131 + page * 173) % 32768;
        }
        input_values[pos] = value;
        pos = pos + 1;
      }
      int block_id = 0;
      int used = 0;
      int total_width = 0;
      int write_index = 0;
      int accumulator = 0;
      int factor = 1;
      while (block_id < 32) {
        int index = block_id * 64;
        int width = 0;
        int power = 1;
        int more = 1;
        while (more > 0) {
          int spikes = 0;
          int sample = 0;
          while (sample < 64) {
            if (input_values[index + sample] >= power) {
              spikes = spikes + 1;
            }
            sample = sample + 1;
          }
          if (spikes <= 8) {
            more = 0;
          } else {
            width = width + 1;
            power = power * 2;
          }
        }
        full_width[block_id] = power;
        total_width = total_width + 64 * width;
        int sample = 0;
        while (sample < 64) {
          int value = input_values[index + sample];
          accumulator = accumulator + (value % power) * factor;
          factor = factor * power;
          while (factor >= 256) {
            packed_bytes[write_index] = accumulator % 256;
            accumulator = accumulator / 256;
            factor = factor / 256;
            write_index = write_index + 1;
          }
          if (value >= power) {
            patches[used] = value;
            patch_signatures[used] = index + sample;
            used = used + 1;
          }
          sample = sample + 1;
        }
        block_id = block_id + 1;
      }
      if (factor > 1) {
        packed_bytes[write_index] = accumulator;
      }
      digest = mix(digest, total_width);
      digest = mix(digest, used);
      pos = 0;
      int next_patch = 0;
      int read_index = 0;
      accumulator = 0;
      factor = 1;
      while (pos < 2048) {
        int width_index = pos / 64;
        int power = full_width[width_index];
        while (factor < power) {
          accumulator = accumulator + packed_bytes[read_index] * factor;
          factor = factor * 256;
          read_index = read_index + 1;
        }
        int value = accumulator % power;
        accumulator = accumulator / power;
        factor = factor / power;
        if (next_patch < used) {
          if (patch_signatures[next_patch] == pos) {
            value = patches[next_patch];
            next_patch = next_patch + 1;
          }
        }
        digest = mix(digest, value);
        pos = pos + 1;
      }
      page = page + 1;
    }
    return digest;
  }
}
