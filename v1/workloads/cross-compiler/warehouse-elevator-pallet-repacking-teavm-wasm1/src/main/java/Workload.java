import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.
  private static final int[] mass = new int[90];
  private static final int[] overflow = new int[90];
  private static final int[] transferred = new int[90];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int run_id = 0;
    while (run_id < 36) {
      int bay = 0;
      while (bay < 90) {
        mass[bay] = 0;
        overflow[bay] = 0;
        transferred[bay] = 0;
        bay = bay + 1;
      }
      int load_id = 0;
      while (load_id < 3810) {
        bay = (13 * load_id + 19 * (load_id / 7) + 23 * run_id) % 90;
        int pieces = 24 + (5 * load_id + 11 * run_id) % 263;
        int left = pieces;
        int routes = 0;
        while (left > 0 && routes < 4) {
          int headroom = 1078 + (61 * bay + 19 * run_id) % 642 - mass[bay];
          int moved = left;
          if (headroom < moved) {
            moved = headroom;
          }
          mass[bay] = mass[bay] + moved;
          transferred[bay] = transferred[bay] + routes * moved;
          left = left - moved;
          bay = (bay + 11) % 90;
          routes = routes + 1;
        }
        overflow[bay] = overflow[bay] + left;
        if (load_id % 7 == 6) {
          int served_bay = (37 * load_id + run_id) % 90;
          mass[served_bay] = mass[served_bay] / 4;
        }
        load_id = load_id + 1;
      }
      bay = 0;
      while (bay < 90) {
        digest = mix(digest, mass[bay] + 5 * overflow[bay] + transferred[bay]);
        bay = bay + 1;
      }
      run_id = run_id + 1;
    }
    return digest;
  }
}
