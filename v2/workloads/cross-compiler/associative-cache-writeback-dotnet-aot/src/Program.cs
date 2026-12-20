using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.
    private static readonly int[] tags = new int[256];
    private static readonly int[] dirty = new int[256];
    private static readonly int[] ages = new int[64];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var trace_id = 0;
      while (trace_id < 32) {
        var line = 0;
        while (line < 256) {
          tags[line] = -1;
          dirty[line] = 0;
          line = line + 1;
        }
        var set_id = 0;
        while (set_id < 64) {
          ages[set_id] = 0;
          set_id = set_id + 1;
        }
        var misses = 0;
        var flushes = 0;
        var request = 0;
        while (request < 12288) {
          var row = request / 192;
          var col = request % 192;
          var address = ((row % 12) * 193 + (col / 24) * 31 + trace_id * 17) * 64;
          if (col % 7 < 3) {
            address = ((row * 97 + col * 83 + trace_id * 61) % 4096) * 64;
          }
          var block = address / 64;
          set_id = block % 64;
          var tag = block / 64;
          var based = 4 * set_id;
          var selected = 4;
          var way = 0;
          while (way < 4) {
            if (tags[based + way] == tag) {
              selected = way;
            }
            way = way + 1;
          }
          var state = ages[set_id];
          var root_bit = state % 2;
          var left_bit = (state / 2) % 2;
          var right_bit = state / 4;
          if (selected == 4) {
            misses = misses + 1;
            selected = left_bit;
            if (root_bit == 1) {
              selected = 2 + right_bit;
            }
            way = 4;
            while (way > 0) {
              way = way - 1;
              if (tags[based + way] < 0) {
                selected = way;
              }
            }
            line = based + selected;
            flushes = flushes + dirty[line];
            tags[line] = tag;
            dirty[line] = 0;
          }
          line = based + selected;
          if ((row + 3 * col + trace_id) % 13 < 4) {
            dirty[line] = 1;
          }
          if (selected < 2) {
            root_bit = 1;
            left_bit = 1 - selected;
          } else {
            root_bit = 0;
            right_bit = 3 - selected;
          }
          ages[set_id] = root_bit + 2 * left_bit + 4 * right_bit;
          if (request % 199 == 0) {
            digest = mix(digest, misses);
            digest = mix(digest, flushes);
          }
          request = request + 1;
        }
        digest = mix(digest, misses);
        digest = mix(digest, flushes);
        trace_id = trace_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
