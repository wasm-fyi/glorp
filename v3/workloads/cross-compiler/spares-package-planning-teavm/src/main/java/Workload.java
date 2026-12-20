import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Finds minimum shipping cost across spare-part package types with stock limits and demand bands.
  private static final int[] optimal = new int[769];
  private static final int[] pending_cost = new int[769];
  private static final int[] picks = new int[3845];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int center = 0;
    while (center < 28) {
      int demand = 0;
      while (demand <= 768) {
        optimal[demand] = 999999;
        demand = demand + 1;
      }
      optimal[0] = 0;
      int pack_kind = 0;
      while (pack_kind < 5) {
        int units = 11 + (pack_kind * 23 + center * 7) % 43;
        int postage = units * (4 + pack_kind) + (center * 31 + pack_kind * 19) % 53;
        int stock = 6 + (center * 17 + pack_kind * 23) % 12;
        demand = 0;
        while (demand <= 768) {
          int count = 0;
          int balance = demand;
          int best = 999999;
          int best_count = 0;
          while (balance >= 0 && count <= stock) {
            int proposed = optimal[balance] + count * postage;
            if (proposed < best) {
              best = proposed;
              best_count = count;
            }
            balance = balance - units;
            count = count + 1;
          }
          pending_cost[demand] = best;
          picks[pack_kind * 769 + demand] = best_count;
          demand = demand + 1;
        }
        demand = 0;
        while (demand <= 768) {
          optimal[demand] = pending_cost[demand];
          demand = demand + 1;
        }
        pack_kind = pack_kind + 1;
      }
      int index = 0;
      while (index < 80) {
        demand = 60 + (index * 17 + center * 13) % 654;
        int candidate = demand;
        int chosen = demand;
        int min_cost = 999999;
        while (candidate <= demand + 24) {
          int fee = optimal[candidate] + 13 * (candidate - demand);
          if (fee < min_cost) {
            min_cost = fee;
            chosen = candidate;
          }
          candidate = candidate + 1;
        }
        digest = mix(digest, min_cost);
        digest = mix(digest, chosen);
        if (min_cost < 999999) {
          pack_kind = 5;
          while (pack_kind > 0) {
            pack_kind = pack_kind - 1;
            int count = picks[pack_kind * 769 + chosen];
            digest = mix(digest, count);
            int units = 11 + (pack_kind * 23 + center * 7) % 43;
            chosen = chosen - count * units;
          }
        }
        index = index + 1;
      }
      center = center + 1;
    }
    return digest;
  }
}
