import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
  private static final int[] energy = new int[192];
  private static final int[] price = new int[193];
  private static final int[] cheaper = new int[193];
  private static final int[] station_stack = new int[193];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int route = 0;
    while (route < 32) {
      int i = 0;
      int capacity = 30 + route % 11;
      while (i < 192) {
        energy[i] = 2 + (i * 17 + route * 11 + (i / 9) * 23) % 13;
        price[i] = 3 + (i * 31 + route * 23 + (i / 11) * 17) % 113;
        i = i + 1;
      }
      price[192] = 0;
      station_stack[0] = 192;
      int used = 1;
      i = 192;
      while (i > 0) {
        i = i - 1;
        int dropping = 1;
        while (used > 0 && dropping > 0) {
          int ahead = station_stack[used - 1];
          if (price[ahead] >= price[i]) {
            used = used - 1;
          } else {
            dropping = 0;
          }
        }
        cheaper[i] = station_stack[used - 1];
        station_stack[used] = i;
        used = used + 1;
      }
      int stored = 0;
      int expense = 0;
      i = 0;
      while (i < 192) {
        int desired = 0;
        int j = i;
        while (j < cheaper[i] && desired < capacity) {
          desired = desired + energy[j];
          j = j + 1;
        }
        if (desired > capacity) {
          desired = capacity;
        }
        if (desired > stored) {
          expense = expense + (desired - stored) * price[i];
          stored = desired;
        }
        stored = stored - energy[i];
        i = i + 1;
      }
      digest = mix(digest, expense);
      route = route + 1;
    }
    return digest;
  }
}
