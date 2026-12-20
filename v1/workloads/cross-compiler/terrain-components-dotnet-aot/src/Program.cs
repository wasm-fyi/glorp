using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Union-find labeling of islands in tiled categorical terrain with per-region bounds.
    private static readonly int[] label = new int[9600];
    private static readonly int[] size = new int[9600];
    private static readonly int[] mins = new int[9600];
    private static readonly int[] maxs = new int[9600];
    private static int root(int x) {
      var node = x;
      while (label[node] != node) {
        label[node] = label[label[node]];
        node = label[node];
      }
      return node;
    }
    private static int merge(int first, int second) {
      var a = root(first);
      var b = root(second);
      if (a != b) {
        if (size[b] > size[a] || (size[b] == size[a] && b < a)) {
          var temp = a;
          a = b;
          b = temp;
        }
        label[b] = a;
        size[a] = size[a] + size[b];
        if (mins[b] < mins[a]) {
          mins[a] = mins[b];
        }
        if (maxs[b] > maxs[a]) {
          maxs[a] = maxs[b];
        }
      }
      return 0;
    }
    private static int land(int p, int season) {
      var x = p % 120;
      var y = p / 120;
      return (((x / 9) * (y / 7) * 5 + (x * 79 + y * 43 + season * 37) % 53) % 37) / 17;
    }
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var season = 0;
      while (season < 30) {
        var p = 0;
        while (p < 9600) {
          label[p] = p;
          size[p] = 1;
          mins[p] = p;
          maxs[p] = p;
          p = p + 1;
        }
        p = 0;
        while (p < 9600) {
          var h = land(p, season);
          if (h != 0) {
            if (p % 120 != 0 && land(p - 1, season) == h) {
              _ = merge(p, p - 1);
            }
            if (p >= 120 && land(p - 120, season) == h) {
              _ = merge(p, p - 120);
            }
          }
          p = p + 1;
        }
        p = 0;
        while (p < 9600) {
          if (land(p, season) != 0) {
            var r = root(p);
            if (p == mins[r]) {
              digest = mix(digest, p);
              digest = mix(digest, size[r]);
              digest = mix(digest, maxs[r]);
            }
          }
          p = p + 1;
        }
        season = season + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
