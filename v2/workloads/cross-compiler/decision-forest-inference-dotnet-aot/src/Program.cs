using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.
    private static readonly int[] feature_id = new int[744];
    private static readonly int[] thresholds = new int[744];
    private static readonly int[] missing_direction = new int[744];
    private static readonly int[] leaf_class = new int[768];
    private static readonly int[] sensors = new int[16];
    private static readonly int[] scores = new int[8];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var scenario = 0;
      while (scenario < 22) {
        var tree = 0;
        while (tree < 24) {
          var node_id = 0;
          while (node_id < 31) {
            var index = tree * 31 + node_id;
            feature_id[index] = (tree * 19 + node_id * 31 + scenario * 13) % 16;
            thresholds[index] = 80 + (index * 97 + scenario * 83 + (index / 17) * 31) % 364;
            missing_direction[index] = (tree * 71 + node_id * 59 + scenario * 43) % 2;
            node_id = node_id + 1;
          }
          var leaf = 0;
          while (leaf < 32) {
            var index = tree * 32 + leaf;
            leaf_class[index] = (index * 13 + (index / 19) * 17 + scenario * 19) % 8;
            leaf = leaf + 1;
          }
          tree = tree + 1;
        }
        var observation = 0;
        while (observation < 1024) {
          var field = 0;
          while (field < 16) {
            sensors[field] = (observation * (13 + field * 17) + scenario * 31 + (observation / 23) * 19) % 512;
            if ((observation * 31 + field * 37 + scenario * 23) % 43 < 8) {
              sensors[field] = -1;
            }
            field = field + 1;
          }
          var class_id = 0;
          while (class_id < 8) {
            scores[class_id] = 0;
            class_id = class_id + 1;
          }
          tree = 0;
          while (tree < 24) {
            var node_id = 0;
            while (node_id < 31) {
              var index = tree * 31 + node_id;
              field = feature_id[index];
              var value = sensors[field];
              var direction = missing_direction[index];
              if (value >= 0) {
                direction = 0;
                if (value > thresholds[index]) {
                  direction = 1;
                }
              }
              node_id = 2 * node_id + direction + 1;
            }
            class_id = leaf_class[tree * 32 + node_id - 31];
            scores[class_id] = scores[class_id] + 1 + tree % 4;
            tree = tree + 1;
          }
          var predicted = 0;
          class_id = 1;
          while (class_id < 8) {
            if (scores[class_id] > scores[predicted]) {
              predicted = class_id;
            }
            class_id = class_id + 1;
          }
          digest = mix(digest, predicted * 128 + scores[predicted]);
          observation = observation + 1;
        }
        scenario = scenario + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
