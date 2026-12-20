using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
    private static readonly int[] optimal = new int[512];
    private static readonly int[] next_cost = new int[512];
    private static readonly int[] merged_map = new int[512];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var project = 0;
      while (project < 48) {
        var subset = 0;
        while (subset < 512) {
          optimal[subset] = 20000;
          subset = subset + 1;
        }
        optimal[0] = 0;
        var worker = 0;
        while (worker < 57) {
          var skills = (worker * 53 + project * 31 + (worker / 11) * 173) % 512;
          var charge = 31 + (worker * 71 + project * 13 + (worker / 5) * 19) % 877;
          subset = 0;
          while (subset < 512) {
            next_cost[subset] = optimal[subset];
            subset = subset + 1;
          }
          merged_map[0] = skills;
          var stride = 1;
          while (stride < 512) {
            var added = 0;
            if ((skills / stride) % 2 == 0) {
              added = stride;
            }
            subset = 0;
            while (subset < stride) {
              merged_map[subset + stride] = merged_map[subset] + added;
              subset = subset + 1;
            }
            stride = stride * 2;
          }
          subset = 0;
          while (subset < 512) {
            var merged = merged_map[subset];
            var quote = optimal[subset] + charge;
            if (quote < next_cost[merged]) {
              next_cost[merged] = quote;
            }
            subset = subset + 1;
          }
          subset = 0;
          while (subset < 512) {
            optimal[subset] = next_cost[subset];
            subset = subset + 1;
          }
          worker = worker + 1;
        }
        var bit = 1;
        while (bit < 512) {
          subset = 0;
          while (subset < 512) {
            if ((subset / bit) % 2 == 0) {
              var bigger = subset + bit;
              if (optimal[bigger] < optimal[subset]) {
                optimal[subset] = optimal[bigger];
              }
            }
            subset = subset + 1;
          }
          bit = bit * 2;
        }
        subset = 0;
        while (subset < 512) {
          digest = mix(digest, optimal[subset]);
          subset = subset + 1;
        }
        project = project + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
