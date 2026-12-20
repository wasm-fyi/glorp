import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Reconciles order books through a call auction with volume, imbalance and midpoint tie-breaking.
let ask_at = Prim.Array_init<Int32>(256, 0);
let bid_at = Prim.Array_init<Int32>(256, 0);
let limit_price = Prim.Array_init<Int32>(1536, 0);
let quantity = Prim.Array_init<Int32>(1536, 0);
let side = Prim.Array_init<Int32>(1536, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var auction : Int32 = 0;
  while (auction < 32) {
    var price : Int32 = 0;
    while (price < 256) {
      ask_at[toIndex(price)] := 0;
      bid_at[toIndex(price)] := 0;
      price := price + 1;
    };
    var order : Int32 = 0;
    var total_buy : Int32 = 0;
    while (order < 1536) {
      var direction : Int32 = (order * 37 + (order / 17) * 31 + auction * 41) % 2;
      var price : Int32 = 60 + (order * 59 + (order / 37) * auction * 73 + auction * 19) % 137;
      var shares : Int32 = 1 + (order * 71 + auction * 31 + (order / 13) * 37) % 105;
      limit_price[toIndex(order)] := price;
      quantity[toIndex(order)] := shares;
      side[toIndex(order)] := direction;
      if (direction == 0) {
        ask_at[toIndex(price)] := ask_at[toIndex(price)] + shares;
      } else {
        bid_at[toIndex(price)] := bid_at[toIndex(price)] + shares;
        total_buy := total_buy + shares;
      };
      order := order + 1;
    };
    price := 0;
    var open_sell : Int32 = 0;
    var open_buy : Int32 = total_buy;
    var best_count : Int32 = 0;
    var imbalance : Int32 = 1000000;
    var proximity : Int32 = 1000000;
    var clearing : Int32 = 0;
    while (price < 256) {
      open_sell := open_sell + ask_at[toIndex(price)];
      var count : Int32 = open_sell;
      if (open_buy < count) {
        count := open_buy;
      };
      var diff : Int32 = open_buy - open_sell;
      if (diff < 0) {
        diff := 0 - diff;
      };
      var distance : Int32 = price - (119 + auction % 16);
      if (distance < 0) {
        distance := 0 - distance;
      };
      if (count > best_count or (count == best_count and diff < imbalance) or (count == best_count and diff == imbalance and distance < proximity)) {
        best_count := count;
        imbalance := diff;
        proximity := distance;
        clearing := price;
      };
      open_buy := open_buy - bid_at[toIndex(price)];
      price := price + 1;
    };
    digest := mix(digest, clearing);
    digest := mix(digest, best_count);
    var remaining_buy : Int32 = best_count;
    var remaining_sell : Int32 = best_count;
    order := 0;
    while (order < 1536) {
      var filled : Int32 = 0;
      var shares : Int32 = quantity[toIndex(order)];
      if (side[toIndex(order)] == 0 and limit_price[toIndex(order)] <= clearing) {
        filled := remaining_sell;
        if (shares < filled) {
          filled := shares;
        };
        remaining_sell := remaining_sell - filled;
      };
      if (side[toIndex(order)] == 1 and limit_price[toIndex(order)] >= clearing) {
        filled := remaining_buy;
        if (shares < filled) {
          filled := shares;
        };
        remaining_buy := remaining_buy - filled;
      };
      if (filled > 0) {
        digest := mix(digest, order);
        digest := mix(digest, filled);
      };
      order := order + 1;
    };
    auction := auction + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
