import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
let last_time = Prim.Array_init<Int32>(1536, 0);
let last_zone = Prim.Array_init<Int32>(1536, 0);
let paid_today = Prim.Array_init<Int32>(1536, 0);
let day_of_card = Prim.Array_init<Int32>(1536, 0);
let operator_money = Prim.Array_init<Int32>(12, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var trace : Int32 = 0;
  while (trace < 20) {
    var card : Int32 = 0;
    while (card < 1536) {
      day_of_card[toIndex(card)] := -1;
      last_time[toIndex(card)] := -720;
      last_zone[toIndex(card)] := 0;
      paid_today[toIndex(card)] := 0;
      card := card + 1;
    };
    var day : Int32 = 0;
    while (day < 21) {
      var operator : Int32 = 0;
      while (operator < 12) {
        operator_money[toIndex(operator)] := 0;
        operator := operator + 1;
      };
      var event : Int32 = 0;
      var waived : Int32 = 0;
      while (event < 6144) {
        var minute : Int32 = event * 15 / 64;
        var timepoint : Int32 = day * 1440 + minute;
        var region : Int32 = (trace * 29 + day * 7 + event / 96) % 37;
        card := (event * 109 + event / 13 * 37 + region * 41) % 1536;
        operator := (card * 19 + event / 7 + trace) % 12;
        var zone : Int32 = (event / 17 + operator * 3 + day * 5) % 8;
        var baseline : Int32 = 140 + 53 * zone + 7 * (operator % 3);
        var cap : Int32 = 850 + 45 * (card % 5);
        if (card % 11 < 4) {
          baseline := baseline * 2 / 3;
          cap := cap * 2 / 3;
        };
        if (day_of_card[toIndex(card)] != day) {
          day_of_card[toIndex(card)] := day;
          paid_today[toIndex(card)] := 0;
        };
        var fare : Int32 = baseline;
        if (timepoint - last_time[toIndex(card)] <= 87) {
          var upgrade : Int32 = zone - last_zone[toIndex(card)];
          fare := 0;
          if (upgrade > 0) {
            fare := 53 * upgrade;
          };
          if (fare > baseline) {
            fare := baseline;
          };
        };
        if (paid_today[toIndex(card)] + fare > cap) {
          fare := cap - paid_today[toIndex(card)];
        };
        waived := waived + baseline - fare;
        operator_money[toIndex(operator)] := operator_money[toIndex(operator)] + fare;
        paid_today[toIndex(card)] := paid_today[toIndex(card)] + fare;
        last_time[toIndex(card)] := timepoint;
        last_zone[toIndex(card)] := zone;
        event := event + 1;
      };
      digest := mix(digest, waived);
      operator := 0;
      while (operator < 12) {
        digest := mix(digest, operator_money[toIndex(operator)]);
        operator := operator + 1;
      };
      day := day + 1;
    };
    trace := trace + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
