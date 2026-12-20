import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.
  private static final int[] keys = new int[15];
  private static final int[] scores = new int[15];
  private static final int[] exact = new int[15];
  private static final int[] orders = new int[19200];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int market = 0;
    while (market < 24) {
      int slot = 0;
      while (slot < 15) {
        keys[slot] = 0;
        scores[slot] = 0;
        exact[slot] = 0;
        slot = slot + 1;
      }
      int order = 0;
      while (order < 19200) {
        int sku = (order * 83 + (order / 91) * 31 + market * 37) % 8192;
        int channel = (order * 31 + (order / 41) * 9 + market * 11) % 89;
        if (channel < 35) {
          sku = (market * 11 + channel % 3 * 79) % 8192;
        } else if (channel < 51) {
          sku = (market * 13 + channel % 5 * 7) % 8192;
        }
        orders[order] = sku;
        int vacancy = 15;
        int match_slot = 15;
        slot = 0;
        while (slot < 15) {
          if (scores[slot] == 0 && vacancy == 15) {
            vacancy = slot;
          }
          if (scores[slot] > 0 && keys[slot] == sku) {
            match_slot = slot;
          }
          slot = slot + 1;
        }
        if (match_slot < 15) {
          scores[match_slot] = scores[match_slot] + 1;
        } else if (vacancy < 15) {
          scores[vacancy] = 1;
          keys[vacancy] = sku;
        } else {
          slot = 0;
          while (slot < 15) {
            scores[slot] = scores[slot] - 1;
            slot = slot + 1;
          }
        }
        order = order + 1;
      }
      order = 0;
      while (order < 19200) {
        slot = 0;
        while (slot < 15) {
          if (scores[slot] > 0 && keys[slot] == orders[order]) {
            exact[slot] = exact[slot] + 1;
          }
          slot = slot + 1;
        }
        order = order + 1;
      }
      int cutoff = 0;
      int emitted = 1;
      while (emitted > 0) {
        int winner = 8192;
        int count = 0;
        slot = 0;
        while (slot < 15) {
          if (exact[slot] > 1200 && keys[slot] >= cutoff && keys[slot] < winner) {
            winner = keys[slot];
            count = exact[slot];
          }
          slot = slot + 1;
        }
        if (winner < 8192) {
          digest = mix(digest, winner);
          digest = mix(digest, count);
          cutoff = winner + 1;
        } else {
          emitted = 0;
        }
      }
      digest = mix(digest, market);
      market = market + 1;
    }
    return digest;
  }
}
