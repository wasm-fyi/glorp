import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Extracts nondominated capacity options across cost, latency and energy using an ordered dominance index.
let list_head = Prim.Array_init<Int32>(128, 0);
let list_next = Prim.Array_init<Int32>(1025, 0);
let latency = Prim.Array_init<Int32>(1025, 0);
let energy = Prim.Array_init<Int32>(1025, 0);
let min_energy = Prim.Array_init<Int32>(128, 0);
let accepted = Prim.Array_init<Int32>(1025, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var scenario : Int32 = 0;
  while (scenario < 38) {
    var price : Int32 = 0;
    while (price < 128) {
      list_head[toIndex(price)] := 0;
      min_energy[toIndex(price)] := 256;
      price := price + 1;
    };
    var item : Int32 = 1;
    while (item <= 1024) {
      price := (item * 47 + (item / 19) * 31 + scenario * 53) % 128;
      latency[toIndex(item)] := (item * 13 + (item / 29) * 17 + scenario * 79) % 128;
      energy[toIndex(item)] := (item * 37 + (item / 11) * 13 + scenario * 43) % 256;
      list_next[toIndex(item)] := list_head[toIndex(price)];
      list_head[toIndex(price)] := item;
      accepted[toIndex(item)] := 0;
      item := item + 1;
    };
    price := 0;
    while (price < 128) {
      item := list_head[toIndex(price)];
      while (item > 0) {
        var delay : Int32 = latency[toIndex(item)];
        var watts : Int32 = energy[toIndex(item)];
        var can_take : Int32 = 1;
        var delay_cut : Int32 = 0;
        while (delay_cut <= delay) {
          if (min_energy[toIndex(delay_cut)] <= watts) {
            can_take := 0;
          };
          delay_cut := delay_cut + 1;
        };
        var neighbor : Int32 = list_head[toIndex(price)];
        while (neighbor > 0 and can_take > 0) {
          var friend_delay : Int32 = latency[toIndex(neighbor)];
          var friend_watts : Int32 = energy[toIndex(neighbor)];
          if (friend_delay <= delay and friend_watts <= watts) {
            if (friend_delay < delay or friend_watts < watts) {
              can_take := 0;
            };
          };
          neighbor := list_next[toIndex(neighbor)];
        };
        accepted[toIndex(item)] := can_take;
        item := list_next[toIndex(item)];
      };
      item := list_head[toIndex(price)];
      while (item > 0) {
        var delay : Int32 = latency[toIndex(item)];
        var watts : Int32 = energy[toIndex(item)];
        if (watts < min_energy[toIndex(delay)]) {
          min_energy[toIndex(delay)] := watts;
        };
        item := list_next[toIndex(item)];
      };
      price := price + 1;
    };
    item := 1;
    while (item <= 1024) {
      if (accepted[toIndex(item)] == 1) {
        digest := mix(digest, item);
        digest := mix(digest, latency[toIndex(item)] * 256 + energy[toIndex(item)]);
      };
      item := item + 1;
    };
    digest := mix(digest, scenario);
    scenario := scenario + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
