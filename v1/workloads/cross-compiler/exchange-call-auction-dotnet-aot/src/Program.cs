using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
    private static readonly int[] ask_at = new int[256];
    private static readonly int[] bid_at = new int[256];
    private static readonly int[] limit_price = new int[1536];
    private static readonly int[] quantity = new int[1536];
    private static readonly int[] side = new int[1536];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var auction = 0;
      while (auction < 32) {
        var price = 0;
        while (price < 256) {
          ask_at[price] = 0;
          bid_at[price] = 0;
          price = price + 1;
        }
        var order = 0;
        var total_buy = 0;
        while (order < 1536) {
          var direction = (order * 37 + (order / 17) * 31 + auction * 41) % 2;
          var price_2 = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137;
          var shares = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105;
          limit_price[order] = price_2;
          quantity[order] = shares;
          side[order] = direction;
          if (direction == 0) {
            ask_at[price_2] = ask_at[price_2] + shares;
          } else {
            bid_at[price_2] = bid_at[price_2] + shares;
            total_buy = total_buy + shares;
          }
          order = order + 1;
        }
        price = 0;
        var open_sell = 0;
        var open_buy = total_buy;
        var best_count = 0;
        var imbalance = 1000000;
        var proximity = 1000000;
        var clearing = 0;
        while (price < 256) {
          open_sell = open_sell + ask_at[price];
          var count = open_sell;
          if (open_buy < count) {
            count = open_buy;
          }
          var diff = open_buy - open_sell;
          if (diff < 0) {
            diff = 0 - diff;
          }
          var distance = price - (119 + auction % 16);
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
        var remaining_buy = best_count;
        var remaining_sell = best_count;
        order = 0;
        while (order < 1536) {
          var filled = 0;
          var shares_2 = quantity[order];
          if (side[order] == 0 && limit_price[order] <= clearing) {
            filled = remaining_sell;
            if (shares_2 < filled) {
              filled = shares_2;
            }
            remaining_sell = remaining_sell - filled;
          }
          if (side[order] == 1 && limit_price[order] >= clearing) {
            filled = remaining_buy;
            if (shares_2 < filled) {
              filled = shares_2;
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

    public static int Main() => Reconcile();
}
