import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
  private static final int[] bags = new int[85];
  private static final int[] exchanges = new int[85];
  private static final int[] failures = new int[85];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int schedule = 0;
    while (schedule < 31) {
      int line_id = 0;
      while (line_id < 85) {
        bags[line_id] = 0;
        exchanges[line_id] = 0;
        failures[line_id] = 0;
        line_id = line_id + 1;
      }
      int flight = 0;
      while (flight < 1910) {
        line_id = (17 * flight + 5 * (flight / 13) + schedule * 11) % 85;
        int candidate = (line_id + 23) % 85;
        int load_size = 7 + (flight * 31 + schedule * 13) % 147;
        if (bags[line_id] + load_size > 161 && bags[candidate] + load_size <= 161) {
          exchanges[line_id] = exchanges[line_id] + load_size;
          line_id = candidate;
        }
        if (bags[line_id] + load_size > 161) {
          failures[line_id] = failures[line_id] + load_size;
        } else {
          bags[line_id] = bags[line_id] + load_size;
        }
        if (flight % 3 == 2) {
          int exit_line = (31 * flight + schedule) % 85;
          bags[exit_line] = bags[exit_line] / 3;
        }
        flight = flight + 1;
      }
      line_id = 0;
      while (line_id < 85) {
        digest = mix(digest, bags[line_id] + 3 * exchanges[line_id] + 11 * failures[line_id]);
        line_id = line_id + 1;
      }
      schedule = schedule + 1;
    }
    return digest;
  }
}
