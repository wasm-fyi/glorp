using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Aho-Corasick matching over symbol streams with inherited suffix matches.
    private static readonly int[] edge = new int[16384];
    private static readonly int[] fail = new int[1024];
    private static readonly int[] output = new int[1024];
    private static readonly int[] queue = new int[1024];
    private static int symbol(int word, int offset, int dictionary) {
      return ((word / (offset + 1)) * 37 + (word % (offset + 3)) * 53 + offset * dictionary) % 16;
    }
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var dictionary = 0;
      while (dictionary < 16) {
        var i = 0;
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
        var nodes = 1;
        var word = 0;
        while (word < 96) {
          var length = 2 + (word + dictionary) % 8;
          var pos = 0;
          var state = 0;
          while (pos < length) {
            var key = state * 16 + symbol(word, pos, dictionary);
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
        var read = 0;
        var written = 0;
        i = 0;
        while (i < 16) {
          if (edge[i] != 0) {
            queue[written] = edge[i];
            written = written + 1;
          }
          i = i + 1;
        }
        while (read < written) {
          var node = queue[read];
          read = read + 1;
          i = 0;
          while (i < 16) {
            var slot = node * 16 + i;
            var next = edge[slot];
            var fallback = edge[fail[node] * 16 + i];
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
        var state_2 = 0;
        i = 0;
        while (i < 16384) {
          var slot_2 = i % 29;
          var word_2 = (i / 29 * 37 + dictionary * 13) % 96;
          var ch = ((i * 893 + (i / 7) * 71) / 13) % 16;
          if (slot_2 < 2 + (word_2 + dictionary) % 8) {
            ch = symbol(word_2, slot_2, dictionary);
          }
          state_2 = edge[state_2 * 16 + ch];
          digest = mix(digest, output[state_2]);
          i = i + 1;
        }
        dictionary = dictionary + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
