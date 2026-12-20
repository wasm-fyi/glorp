using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
    private static readonly int[] received = new int[4096];
    private static readonly int[] payload_bytes = new int[4096];
    private static readonly int[] burst_order = new int[256];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var stream_id = 0;
      while (stream_id < 32) {
        var pos = 0;
        while (pos < 4096) {
          received[pos] = 0;
          payload_bytes[pos] = 0;
          pos = pos + 1;
        }
        var item = 0;
        while (item < 256) {
          burst_order[item] = (73 * item + stream_id * 31) % 256;
          item = item + 1;
        }
        item = 0;
        var delivered = 0;
        var duplicates = 0;
        while (item < 256) {
          var fragment = burst_order[item];
          var fixture_base = fragment * 16;
          var size = 16 + (fragment * 17 + stream_id * 13) % 27;
          if (fixture_base + size > 4096) {
            size = 4096 - fixture_base;
          }
          var local_pos = 0;
          while (local_pos < size) {
            pos = fixture_base + local_pos;
            if (received[pos] == 1) {
              duplicates = duplicates + 1;
            } else {
              received[pos] = 1;
              payload_bytes[pos] = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251;
            }
            local_pos = local_pos + 1;
          }
          var open_stream = 1;
          var flushed = 0;
          while (delivered < 4096 && open_stream > 0) {
            if (received[delivered] == 1) {
              digest = mix(digest, payload_bytes[delivered]);
              delivered = delivered + 1;
              flushed = flushed + 1;
            } else {
              open_stream = 0;
            }
          }
          digest = mix(digest, flushed);
          item = item + 1;
        }
        digest = mix(digest, delivered);
        digest = mix(digest, duplicates);
        stream_id = stream_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
