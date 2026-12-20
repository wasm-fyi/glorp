using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
    private static readonly int[] start = new int[384];
    private static readonly int[] finish = new int[384];
    private static readonly int[] reward = new int[384];
    private static readonly int[] prev = new int[384];
    private static readonly int[] optimum = new int[385];
    private static readonly int[] take = new int[384];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var calendar = 0;
      while (calendar < 60) {
        var i = 0;
        while (i < 384) {
          var s = (i * 941 + (i / 17) * 53 + calendar * 829) % 4096;
          var e = s + (i * i + calendar * 23) % 127 + 1;
          var w = (i * 127 + calendar * (i % 19)) % 281 + 1;
          var j = i;
          while (j > 0 && finish[j - 1] > e) {
            finish[j] = finish[j - 1];
            reward[j] = reward[j - 1];
            start[j] = start[j - 1];
            j = j - 1;
          }
          finish[j] = e;
          reward[j] = w;
          start[j] = s;
          i = i + 1;
        }
        optimum[0] = 0;
        i = 0;
        while (i < 384) {
          var lo = 0;
          var hi = i;
          while (lo < hi) {
            var mid = (lo + hi) / 2;
            if (finish[mid] <= start[i]) {
              lo = mid + 1;
            } else {
              hi = mid;
            }
          }
          prev[i] = lo;
          var gain = reward[i] + optimum[lo];
          take[i] = 0;
          optimum[i + 1] = optimum[i];
          if (gain > optimum[i]) {
            take[i] = 1;
            optimum[i + 1] = gain;
          }
          i = i + 1;
        }
        i = 384;
        digest = mix(digest, optimum[i]);
        while (i > 0) {
          var j_2 = i - 1;
          if (take[j_2] != 0) {
            digest = mix(digest, start[j_2]);
            digest = mix(digest, finish[j_2]);
            i = prev[j_2];
          } else {
            i = j_2;
          }
        }
        calendar = calendar + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
