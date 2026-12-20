import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
  private static final int[] accepted = new int[64];
  private static final int[] waits = new int[64];
  private static final int[] active_staff = new int[64];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int cycle = 0;
    while (cycle < 33) {
      int depot = 0;
      while (depot < 64) {
        accepted[depot] = 0;
        waits[depot] = 0;
        active_staff[depot] = 0;
        depot = depot + 1;
      }
      int minute = 0;
      while (minute < 360) {
        depot = 0;
        while (depot < 64) {
          int inbound = (31 * depot + 29 * minute + (minute / 17) * cycle) % 91;
          int waiting = waits[depot] + inbound;
          if (waiting > 81 && active_staff[depot] < 6) {
            active_staff[depot] = active_staff[depot] + 1;
          } else if (waiting < 29 && active_staff[depot] > 0) {
            active_staff[depot] = active_staff[depot] - 1;
          }
          int shipped = 14 + active_staff[depot] * 6 + depot % 11;
          if (shipped > waiting) {
            shipped = waiting;
          }
          waits[depot] = waiting - shipped;
          if (waits[depot] > 137) {
            waits[depot] = 137;
          }
          accepted[depot] = accepted[depot] + shipped;
          depot = depot + 1;
        }
        minute = minute + 1;
      }
      depot = 0;
      while (depot < 64) {
        digest = mix(digest, accepted[depot] + 91 * waits[depot] + active_staff[depot]);
        depot = depot + 1;
      }
      cycle = cycle + 1;
    }
    return digest;
  }
}
