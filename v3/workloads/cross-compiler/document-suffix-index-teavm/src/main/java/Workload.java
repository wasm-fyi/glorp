import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.
  private static final int[] trans = new int[24576];
  private static final int[] links = new int[3072];
  private static final int[] lengths = new int[3072];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int document = 0;
    while (document < 26) {
      int i = 0;
      while (i < 24576) {
        trans[i] = 0;
        i = i + 1;
      }
      links[1] = 0;
      lengths[1] = 0;
      int used = 2;
      int last = 1;
      int pos = 0;
      while (pos < 1440) {
        int symbol = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8;
        int fresh = used;
        used = used + 1;
        lengths[fresh] = lengths[last] + 1;
        int cursor = last;
        int updating = 1;
        while (cursor > 0 && updating > 0) {
          int edge = 8 * cursor + symbol;
          if (trans[edge] == 0) {
            trans[edge] = fresh;
            cursor = links[cursor];
          } else {
            updating = 0;
          }
        }
        if (cursor == 0) {
          links[fresh] = 1;
        } else {
          int target = trans[8 * cursor + symbol];
          if (lengths[cursor] + 1 == lengths[target]) {
            links[fresh] = target;
          } else {
            int copy = used;
            used = used + 1;
            lengths[copy] = lengths[cursor] + 1;
            links[copy] = links[target];
            i = 0;
            while (i < 8) {
              trans[8 * copy + i] = trans[8 * target + i];
              i = i + 1;
            }
            updating = 1;
            while (cursor > 0 && updating > 0) {
              int edge = 8 * cursor + symbol;
              if (trans[edge] == target) {
                trans[edge] = copy;
                cursor = links[cursor];
              } else {
                updating = 0;
              }
            }
            links[target] = copy;
            links[fresh] = copy;
          }
        }
        last = fresh;
        pos = pos + 1;
      }
      int query_id = 0;
      while (query_id < 512) {
        int origin = (query_id * 71 + document * 29) % 1384;
        int size = 3 + (query_id * 31 + document * 21) % 53;
        int state = 1;
        int matched = 0;
        while (matched < size && state > 0) {
          pos = origin + matched;
          int symbol = (pos * 31 + (pos / 13) * 19 + document * (pos % 37)) % 8;
          if (query_id % 3 == 0 && matched == size / 2) {
            symbol = (symbol + 3) % 8;
          }
          state = trans[8 * state + symbol];
          if (state > 0) {
            matched = matched + 1;
          }
        }
        digest = mix(digest, matched);
        query_id = query_id + 1;
      }
      document = document + 1;
    }
    return digest;
  }
}
