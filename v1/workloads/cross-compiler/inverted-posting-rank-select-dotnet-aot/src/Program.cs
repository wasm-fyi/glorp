using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Updates an inverted posting bitmap and answers offset ranks and selected document positions.
    private static readonly int[] posting = new int[6144];
    private static readonly int[] block_count = new int[96];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var index_id = 0;
      while (index_id < 32) {
        var group = 0;
        var total = 0;
        while (group < 96) {
          block_count[group] = 0;
          var local_pos = 0;
          while (local_pos < 64) {
            var doc = group * 64 + local_pos;
            var match_id = 0;
            if ((doc * 83 + (doc / 17) * 193 + index_id * 71) % 109 < 37) {
              match_id = 1;
            }
            posting[doc] = match_id;
            block_count[group] = block_count[group] + match_id;
            total = total + match_id;
            local_pos = local_pos + 1;
          }
          group = group + 1;
        }
        var query_id = 0;
        while (query_id < 3072) {
          var doc_2 = (query_id * 193 + (query_id / 71) * 83 + index_id * 137) % 6144;
          group = doc_2 / 64;
          if (query_id % 4 == 1) {
            var difference = 1 - 2 * posting[doc_2];
            posting[doc_2] = 1 - posting[doc_2];
            block_count[group] = block_count[group] + difference;
            total = total + difference;
          } else if (query_id % 4 == 2) {
            var wanted = 1 + (query_id * 181 + index_id * 173) % total;
            group = 0;
            var advancing = 1;
            while (advancing > 0) {
              if (wanted > block_count[group]) {
                wanted = wanted - block_count[group];
                group = group + 1;
              } else {
                advancing = 0;
              }
            }
            doc_2 = group * 64;
            while (wanted > 0) {
              wanted = wanted - posting[doc_2];
              doc_2 = doc_2 + 1;
            }
            digest = mix(digest, doc_2 - 1);
          } else {
            var earlier = 0;
            var rank = 0;
            while (earlier < group) {
              rank = rank + block_count[earlier];
              earlier = earlier + 1;
            }
            var cursor = group * 64;
            while (cursor < doc_2) {
              rank = rank + posting[cursor];
              cursor = cursor + 1;
            }
            digest = mix(digest, rank);
          }
          query_id = query_id + 1;
        }
        digest = mix(digest, total);
        index_id = index_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
