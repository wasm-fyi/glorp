import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Indexes deterministic gateway prefix tables and resolves destination addresses to the longest installed prefix.
  private static final int[] branch_zero = new int[8192];
  private static final int[] branch_one = new int[8192];
  private static final int[] gateway = new int[8192];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int zone = 0;
    while (zone < 32) {
      int index = 0;
      while (index < 8192) {
        branch_zero[index] = 0;
        branch_one[index] = 0;
        gateway[index] = 0;
        index = index + 1;
      }
      int next_node = 2;
      int entry_id = 0;
      while (entry_id < 432) {
        int address = (entry_id * 9337 + (entry_id / 17) * 9871 + zone * 9677) % 65536;
        int length = 3 + (entry_id * 37 + (entry_id / 23) * 19 + zone * 13) % 14;
        int cursor = 1;
        int power = 32768;
        int depth = 0;
        while (depth < length) {
          int bit = (address / power) % 2;
          int child = branch_zero[cursor];
          if (bit == 1) {
            child = branch_one[cursor];
          }
          if (child == 0) {
            child = next_node;
            next_node = next_node + 1;
            if (bit == 0) {
              branch_zero[cursor] = child;
            } else {
              branch_one[cursor] = child;
            }
          }
          cursor = child;
          power = power / 2;
          depth = depth + 1;
        }
        gateway[cursor] = 1 + (entry_id * 113 + zone * 71) % 251;
        entry_id = entry_id + 1;
      }
      int query_id = 0;
      while (query_id < 3072) {
        int address = (query_id * 9311 + (query_id / 19) * 673 + zone * 397) % 65536;
        int depth = 0;
        int cursor = 1;
        int power = 32768;
        int selected = 0;
        int longest = 0;
        while (cursor > 0 && depth < 16) {
          int bit = (address / power) % 2;
          if (bit == 0) {
            cursor = branch_zero[cursor];
          } else {
            cursor = branch_one[cursor];
          }
          depth = depth + 1;
          if (cursor > 0) {
            if (gateway[cursor] > 0) {
              selected = gateway[cursor];
              longest = depth;
            }
          }
          power = power / 2;
        }
        digest = mix(digest, selected * 32 + longest);
        query_id = query_id + 1;
      }
      zone = zone + 1;
    }
    return digest;
  }
}
