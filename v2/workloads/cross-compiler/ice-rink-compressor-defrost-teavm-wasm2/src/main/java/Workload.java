import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Models refrigeration hysteresis and staggered defrost schedules for a series of rink compressor circuits.
  private static final int[] cooling = new int[32];
  private static final int[] evaporator = new int[32];
  private static final int[] defrost = new int[32];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int week = 0;
    while (week < 46) {
      int circuit = 0;
      while (circuit < 32) {
        cooling[circuit] = 0;
        defrost[circuit] = 0;
        circuit = circuit + 1;
      }
      circuit = 0;
      while (circuit < 32) {
        evaporator[circuit] = 190 + (17 * circuit + week * 11) % 79;
        circuit = circuit + 1;
      }
      int clock = 0;
      while (clock < 1320) {
        int draw = 0;
        circuit = 0;
        while (circuit < 32) {
          int ambient = 1 + (9 * (clock / 11) + week * 7 + circuit) % 7;
          if ((clock + 23 * circuit) % 137 == 0) {
            defrost[circuit] = 4 + circuit % 7;
          }
          if (defrost[circuit] > 0) {
            cooling[circuit] = 0;
            defrost[circuit] = defrost[circuit] - 1;
          } else if (evaporator[circuit] > 211 + circuit % 11) {
            cooling[circuit] = 1;
          } else if (evaporator[circuit] < 174 + circuit % 7) {
            cooling[circuit] = 0;
          }
          evaporator[circuit] = evaporator[circuit] + ambient - cooling[circuit] * (5 + circuit % 6);
          draw = draw + cooling[circuit] * (83 + circuit) + defrost[circuit] * 9;
          circuit = circuit + 1;
        }
        if (clock % 13 == 12) {
          digest = mix(digest, draw);
        }
        clock = clock + 1;
      }
      week = week + 1;
    }
    return digest;
  }
}
