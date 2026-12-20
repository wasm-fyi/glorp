import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Dispatches milling jobs across a rotating tool magazine and accounts for wear dependent tool retirement.
  private static final int[] wear = new int[72];
  private static final int[] installed = new int[72];
  private static final int[] renewals = new int[12];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int batch = 0;
    while (batch < 34) {
      int tool = 0;
      while (tool < 72) {
        wear[tool] = 0;
        installed[tool] = 0;
        tool = tool + 1;
      }
      int band = 0;
      while (band < 12) {
        renewals[band] = 0;
        band = band + 1;
      }
      int operation = 0;
      int cursor = batch % 72;
      int service_time = 0;
      while (operation < 2550) {
        band = (29 * operation + 7 * (operation / 11) + 5 * batch) % 12;
        int depth = 2 + (31 * operation + 3 * batch) % 35;
        int distance = 0;
        int found = 0;
        while (distance < 72 && found == 0) {
          tool = (cursor + distance) % 72;
          if (tool % 12 == band) {
            if (wear[tool] + depth < 210) {
              wear[tool] = wear[tool] + depth;
              installed[tool] = installed[tool] + 1;
              cursor = tool;
              service_time = service_time + distance + depth;
              found = 1;
            } else {
              wear[tool] = 0;
              renewals[band] = renewals[band] + 1;
              service_time = service_time + 23 + distance;
            }
          }
          distance = distance + 1;
        }
        operation = operation + 1;
      }
      band = 0;
      while (band < 12) {
        digest = mix(digest, renewals[band]);
        band = band + 1;
      }
      tool = 0;
      while (tool < 72) {
        digest = mix(digest, installed[tool] + wear[tool]);
        tool = tool + 1;
      }
      digest = mix(digest, service_time);
      batch = batch + 1;
    }
    return digest;
  }
}
