import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Aho-Corasick matching over symbol streams with inherited suffix matches.
  private static final int[] edge = new int[16384];
  private static final int[] fail = new int[1024];
  private static final int[] output = new int[1024];
  private static final int[] queue = new int[1024];
  private static int symbol(int word, int offset, int dictionary) {
    return ((word / (offset + 1)) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16;
  }
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int dictionary = 0;
    while (dictionary < 16) {
      int i = 0;
      while (i < 16384) {
        edge[i] = 0;
        i = i + 1;
      }
      i = 0;
      while (i < 1024) {
        fail[i] = 0;
        output[i] = 0;
        i = i + 1;
      }
      int nodes = 1;
      int word = 0;
      while (word < 96) {
        int length = 2 + (word + dictionary) % 8;
        int pos = 0;
        int state = 0;
        while (pos < length) {
          int key = state * 16 + symbol(word, pos, dictionary);
          if (edge[key] == 0) {
            edge[key] = nodes;
            nodes = nodes + 1;
          }
          state = edge[key];
          pos = pos + 1;
        }
        output[state] = output[state] + word + 1;
        word = word + 1;
      }
      int read = 0;
      int written = 0;
      i = 0;
      while (i < 16) {
        if (edge[i] != 0) {
          queue[written] = edge[i];
          written = written + 1;
        }
        i = i + 1;
      }
      while (read < written) {
        int node = queue[read];
        read = read + 1;
        i = 0;
        while (i < 16) {
          int slot = node * 16 + i;
          int next = edge[slot];
          int fallback = edge[fail[node] * 16 + i];
          if (next == 0) {
            edge[slot] = fallback;
          } else {
            fail[next] = fallback;
            output[next] = output[next] + output[fallback];
            queue[written] = next;
            written = written + 1;
          }
          i = i + 1;
        }
      }
      int state = 0;
      i = 0;
      while (i < 16384) {
        int slot = i % 29;
        int streamWord = (i / 29 * 37 + dictionary * 13) % 96;
        int ch = ((i * 893 + (i / 7) * 71) / 13) % 16;
        if (slot < 2 + (streamWord + dictionary) % 8) {
          ch = symbol(streamWord, slot, dictionary);
        }
        state = edge[state * 16 + ch];
        digest = mix(digest, output[state]);
        i = i + 1;
      }
      dictionary = dictionary + 1;
    }
    return digest;
  }
}
