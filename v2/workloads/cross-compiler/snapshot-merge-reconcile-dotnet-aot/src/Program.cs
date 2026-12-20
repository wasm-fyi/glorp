using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
    private static readonly int[] keys = new int[3072];
    private static readonly int[] clocks = new int[3072];
    private static readonly int[] entries = new int[3072];
    private static readonly int[] heads = new int[3];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var shard = 0;
      while (shard < 32) {
        var replica = 0;
        while (replica < 3) {
          heads[replica] = 0;
          var key = 0;
          var index = 0;
          while (index < 1024) {
            key = key + (index * 29 + shard * 13 + replica * 7) % 4;
            var offset = replica * 1024 + index;
            keys[offset] = key;
            clocks[offset] = 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) % 213;
            entries[offset] = (key * 13 + index * 19 + replica * 31) % 107;
            if ((key + replica * 7 + index) % 11 == 0) {
              entries[offset] = 0;
            }
            index = index + 1;
          }
          replica = replica + 1;
        }
        var pending = 1;
        while (pending > 0) {
          var key_2 = 8192;
          replica = 0;
          while (replica < 3) {
            var cursor = heads[replica];
            if (cursor < 1024) {
              var offset_2 = replica * 1024 + cursor;
              if (keys[offset_2] < key_2) {
                key_2 = keys[offset_2];
              }
            }
            replica = replica + 1;
          }
          if (key_2 == 8192) {
            pending = 0;
          } else {
            var winning_clock = 0;
            var winning_value = 0;
            replica = 0;
            while (replica < 3) {
              var cursor_2 = heads[replica];
              var reading = 1;
              while (cursor_2 < 1024 && reading > 0) {
                var offset_3 = replica * 1024 + cursor_2;
                if (keys[offset_3] == key_2) {
                  if (clocks[offset_3] >= winning_clock) {
                    winning_clock = clocks[offset_3];
                    winning_value = entries[offset_3];
                  }
                  cursor_2 = cursor_2 + 1;
                } else {
                  reading = 0;
                }
              }
              heads[replica] = cursor_2;
              replica = replica + 1;
            }
            if (winning_value > 0) {
              digest = mix(digest, key_2);
              digest = mix(digest, winning_clock * 113 + winning_value);
            }
          }
        }
        digest = mix(digest, shard);
        shard = shard + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
