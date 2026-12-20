import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.
  private static final int[] feature_id = new int[744];
  private static final int[] thresholds = new int[744];
  private static final int[] missing_direction = new int[744];
  private static final int[] leaf_class = new int[768];
  private static final int[] sensors = new int[16];
  private static final int[] scores = new int[8];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int scenario = 0;
    while (scenario < 22) {
      int tree = 0;
      while (tree < 24) {
        int node_id = 0;
        while (node_id < 31) {
          int index = tree * 31 + node_id;
          feature_id[index] = (tree * 19 + node_id * 31 + scenario * 13) % 16;
          thresholds[index] = 80 + (index * 97 + scenario * 83 + (index / 17) * 31) % 364;
          missing_direction[index] = (tree * 71 + node_id * 59 + scenario * 43) % 2;
          node_id = node_id + 1;
        }
        int leaf = 0;
        while (leaf < 32) {
          int index = tree * 32 + leaf;
          leaf_class[index] = (index * 13 + (index / 19) * 17 + scenario * 19) % 8;
          leaf = leaf + 1;
        }
        tree = tree + 1;
      }
      int observation = 0;
      while (observation < 1024) {
        int field = 0;
        while (field < 16) {
          sensors[field] = (observation * (13 + field * 17) + scenario * 31 + (observation / 23) * 19) % 512;
          if ((observation * 31 + field * 37 + scenario * 23) % 43 < 8) {
            sensors[field] = -1;
          }
          field = field + 1;
        }
        int class_id = 0;
        while (class_id < 8) {
          scores[class_id] = 0;
          class_id = class_id + 1;
        }
        tree = 0;
        while (tree < 24) {
          int node_id = 0;
          while (node_id < 31) {
            int index = tree * 31 + node_id;
            field = feature_id[index];
            int value = sensors[field];
            int direction = missing_direction[index];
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
        int predicted = 0;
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
}
