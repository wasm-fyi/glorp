import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Updates an inverted posting bitmap and answers offset ranks and selected document positions.
  private static final int[] posting = new int[6144];
  private static final int[] block_count = new int[96];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int index_id = 0;
    while (index_id < 32) {
      int group = 0;
      int total = 0;
      while (group < 96) {
        block_count[group] = 0;
        int local_pos = 0;
        while (local_pos < 64) {
          int doc = group * 64 + local_pos;
          int match_id = 0;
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
      int query_id = 0;
      while (query_id < 3072) {
        int doc = (query_id * 193 + (query_id / 71) * 83 + index_id * 137) % 6144;
        group = doc / 64;
        if (query_id % 4 == 1) {
          int difference = 1 - 2 * posting[doc];
          posting[doc] = 1 - posting[doc];
          block_count[group] = block_count[group] + difference;
          total = total + difference;
        } else if (query_id % 4 == 2) {
          int wanted = 1 + (query_id * 181 + index_id * 173) % total;
          group = 0;
          int advancing = 1;
          while (advancing > 0) {
            if (wanted > block_count[group]) {
              wanted = wanted - block_count[group];
              group = group + 1;
            } else {
              advancing = 0;
            }
          }
          doc = group * 64;
          while (wanted > 0) {
            wanted = wanted - posting[doc];
            doc = doc + 1;
          }
          digest = mix(digest, doc - 1);
        } else {
          int earlier = 0;
          int rank = 0;
          while (earlier < group) {
            rank = rank + block_count[earlier];
            earlier = earlier + 1;
          }
          int cursor = group * 64;
          while (cursor < doc) {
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
}
