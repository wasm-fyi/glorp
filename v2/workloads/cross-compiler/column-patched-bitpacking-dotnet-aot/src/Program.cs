using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
    private static readonly int[] input_values = new int[2048];
    private static readonly int[] full_width = new int[33];
    private static readonly int[] packed_bytes = new int[4096];
    private static readonly int[] patches = new int[2048];
    private static readonly int[] patch_signatures = new int[2048];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var page = 0;
      while (page < 32) {
        var pos = 0;
        while (pos < 2048) {
          var value = (pos * 73 + page * 97 + (pos / 31) * 191) % (31 + 29 * ((pos / 128 + page) % 13));
          if ((pos * 31 + page * 13) % 97 < 4) {
            value = value + 5300 + (pos * 131 + page * 173) % 32768;
          }
          input_values[pos] = value;
          pos = pos + 1;
        }
        var block_id = 0;
        var used = 0;
        var total_width = 0;
        var write_index = 0;
        var accumulator = 0;
        var factor = 1;
        while (block_id < 32) {
          var index = block_id * 64;
          var width = 0;
          var power = 1;
          var more = 1;
          while (more > 0) {
            var spikes = 0;
            var sample = 0;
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
          var sample_2 = 0;
          while (sample_2 < 64) {
            var value_2 = input_values[index + sample_2];
            accumulator = accumulator + (value_2 % power) * factor;
            factor = factor * power;
            while (factor >= 256) {
              packed_bytes[write_index] = accumulator % 256;
              accumulator = accumulator / 256;
              factor = factor / 256;
              write_index = write_index + 1;
            }
            if (value_2 >= power) {
              patches[used] = value_2;
              patch_signatures[used] = index + sample_2;
              used = used + 1;
            }
            sample_2 = sample_2 + 1;
          }
          block_id = block_id + 1;
        }
        if (factor > 1) {
          packed_bytes[write_index] = accumulator;
        }
        digest = mix(digest, total_width);
        digest = mix(digest, used);
        pos = 0;
        var next_patch = 0;
        var read_index = 0;
        accumulator = 0;
        factor = 1;
        while (pos < 2048) {
          var width_index = pos / 64;
          var power_2 = full_width[width_index];
          while (factor < power_2) {
            accumulator = accumulator + packed_bytes[read_index] * factor;
            factor = factor * 256;
            read_index = read_index + 1;
          }
          var value_3 = accumulator % power_2;
          accumulator = accumulator / power_2;
          factor = factor / power_2;
          if (next_patch < used) {
            if (patch_signatures[next_patch] == pos) {
              value_3 = patches[next_patch];
              next_patch = next_patch + 1;
            }
          }
          digest = mix(digest, value_3);
          pos = pos + 1;
        }
        page = page + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
