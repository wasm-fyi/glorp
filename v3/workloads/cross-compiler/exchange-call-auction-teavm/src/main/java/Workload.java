import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
  private static final int[] ask_at = new int[256];
  private static final int[] bid_at = new int[256];
  private static final int[] limit_price = new int[1536];
  private static final int[] quantity = new int[1536];
  private static final int[] side = new int[1536];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int auction = 0;
    while (auction < 32) {
      int price = 0;
      while (price < 256) {
        ask_at[price] = 0;
        bid_at[price] = 0;
        price = price + 1;
      }
      int order = 0;
      int total_buy = 0;
      while (order < 1536) {
        int direction = (order * 37 + (order / 17) * 31 + auction * 41) % 2;
        int limit = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137;
        int shares = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105;
        limit_price[order] = limit;
        quantity[order] = shares;
        side[order] = direction;
        if (direction == 0) {
          ask_at[limit] = ask_at[limit] + shares;
        } else {
          bid_at[limit] = bid_at[limit] + shares;
          total_buy = total_buy + shares;
        }
        order = order + 1;
      }
      price = 0;
      int open_sell = 0;
      int open_buy = total_buy;
      int best_count = 0;
      int imbalance = 1000000;
      int proximity = 1000000;
      int clearing = 0;
      while (price < 256) {
        open_sell = open_sell + ask_at[price];
        int count = open_sell;
        if (open_buy < count) {
          count = open_buy;
        }
        int diff = open_buy - open_sell;
        if (diff < 0) {
          diff = 0 - diff;
        }
        int distance = price - (119 + auction % 16);
        if (distance < 0) {
          distance = 0 - distance;
        }
        if (count > best_count || (count == best_count && diff < imbalance) || (count == best_count && diff == imbalance && distance < proximity)) {
          best_count = count;
          imbalance = diff;
          proximity = distance;
          clearing = price;
        }
        open_buy = open_buy - bid_at[price];
        price = price + 1;
      }
      digest = mix(digest, clearing);
      digest = mix(digest, best_count);
      int remaining_buy = best_count;
      int remaining_sell = best_count;
      order = 0;
      while (order < 1536) {
        int filled = 0;
        int shares = quantity[order];
        if (side[order] == 0 && limit_price[order] <= clearing) {
          filled = remaining_sell;
          if (shares < filled) {
            filled = shares;
          }
          remaining_sell = remaining_sell - filled;
        }
        if (side[order] == 1 && limit_price[order] >= clearing) {
          filled = remaining_buy;
          if (shares < filled) {
            filled = shares;
          }
          remaining_buy = remaining_buy - filled;
        }
        if (filled > 0) {
          digest = mix(digest, order);
          digest = mix(digest, filled);
        }
        order = order + 1;
      }
      auction = auction + 1;
    }
    return digest;
  }
}
