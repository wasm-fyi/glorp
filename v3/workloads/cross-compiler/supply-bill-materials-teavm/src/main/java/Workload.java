import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
  private static final int[] required = new int[512];
  private static final int[] stock = new int[512];
  private static final int[] ordered = new int[512];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int forecast = 0;
    while (forecast < 40) {
      int item = 0;
      while (item < 512) {
        required[item] = 0;
        if (item > 463) {
          required[item] = 20 + (item * 71 + forecast * 31) % 127;
        }
        stock[item] = (item * 31 + (item / 19) * 17 + forecast * 43) % 93;
        ordered[item] = 0;
        item = item + 1;
      }
      item = 512;
      while (item > 0) {
        item = item - 1;
        int missing = required[item] - stock[item];
        if (missing > 0) {
          int lot = 3 + (item * 13 + forecast * 11) % 41;
          int amount = ((missing + lot - 1) / lot) * lot;
          ordered[item] = amount % 1000003;
          if (item > 0) {
            int requirement = 0;
            int count = 1 + (item * 97 + forecast * 31) % 5;
            while (requirement < count) {
              int component_id = (item * (17 + requirement * 31) + forecast * 19 + (item / 11) * 7) % item;
              int units = 1 + (item * 31 + requirement * 7 + forecast) % 5;
              int projected = required[component_id] + amount * units;
              if (projected > 8000000) {
                projected = 8000000;
              }
              required[component_id] = projected;
              requirement = requirement + 1;
            }
          }
        }
      }
      item = 0;
      while (item < 512) {
        digest = mix(digest, ordered[item]);
        item = item + 1;
      }
      forecast = forecast + 1;
    }
    return digest;
  }
}
