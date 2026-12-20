// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
static int ask_at[256];
static int bid_at[256];
static int limit_price[1536];
static int quantity[1536];
static int side[1536];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(ask_at, 0, sizeof(ask_at));
    __builtin_memset(bid_at, 0, sizeof(bid_at));
}

int benchmark(void) {
  int digest = 17;
  int auction = 0;
  while (auction < 32) {
    reset_working_set();
    int price = 256;
    int order = 0;
    int total_buy = 0;
    while (order < 1536) {
      int direction = (order * 37 + (order / 17) * 31 + auction * 41) % 2;
      int price = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137;
      int shares = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105;
      limit_price[order] = price;
      quantity[order] = shares;
      side[order] = direction;
      if (direction == 0) {
        ask_at[price] = ask_at[price] + shares;
      } else {
        bid_at[price] = bid_at[price] + shares;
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
