import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Computes minimum interchange costs for every pair of stops across commuter timetable snapshots.
  private static final int[] interchange = new int[4096];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int snapshot = 0;
    while (snapshot < 16) {
      int pos = 0;
      while (pos < 4096) {
        int origin = pos / 64;
        int destination = pos % 64;
        int weight = 8192;
        if (origin == destination) {
          weight = 0;
        } else if ((origin * 17 + destination * 31 + snapshot * 13) % 97 < 10) {
          weight = 1 + (pos * 29 + snapshot * 43) % 149;
        } else if (destination == (origin + 1) % 64) {
          weight = 8 + (origin + snapshot) % 23;
        }
        interchange[pos] = weight;
        pos = pos + 1;
      }
      int via = 0;
      while (via < 64) {
        int origin = 0;
        while (origin < 64) {
          int first_leg = interchange[origin * 64 + via];
          int destination = 0;
          while (destination < 64) {
            pos = origin * 64 + destination;
            int cost = first_leg + interchange[via * 64 + destination];
            if (cost < interchange[pos]) {
              interchange[pos] = cost;
            }
            destination = destination + 1;
          }
          origin = origin + 1;
        }
        via = via + 1;
      }
      pos = 0;
      while (pos < 4096) {
        digest = mix(digest, interchange[pos]);
        pos = pos + 1;
      }
      snapshot = snapshot + 1;
    }
    return digest;
  }
}
