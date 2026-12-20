import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Simulates daily river-cascade dispatch under turbine ramp limits, spill events, and minimum downstream flow.
let pool = Prim.Array_init<Int32>(48, 0);
let previous_release = Prim.Array_init<Int32>(48, 0);
let capacity = Prim.Array_init<Int32>(48, 0);
let irrigation_shortfall = Prim.Array_init<Int32>(48, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var basin : Int32 = 0;
  while (basin < 24) {
    var station : Int32 = 0;
    while (station < 48) {
      capacity[toIndex(station)] := 11000 + (station * 1717 + basin * 1277) % 27001;
      pool[toIndex(station)] := capacity[toIndex(station)] * 2 / 3;
      previous_release[toIndex(station)] := 0;
      irrigation_shortfall[toIndex(station)] := 0;
      station := station + 1;
    };
    var day : Int32 = 0;
    while (day < 365) {
      var upstream : Int32 = 0;
      var storm_cycle : Int32 = (day * 13 + day / 17 + basin * 31) % 97;
      var energy : Int32 = 0;
      var overflow : Int32 = 0;
      station := 0;
      while (station < 48) {
        var inflow : Int32 = (day * 151 + station * 83 + basin * 47) % 989;
        if (storm_cycle > 78 and (station * 19 + day * 7) % 39 < 23) {
          inflow := inflow + 1017 + storm_cycle * 43;
        };
        var demand : Int32 = 850 + (station * 59 + basin * 173 + day * 23) % 2400;
        var stored : Int32 = pool[toIndex(station)] + upstream + inflow;
        var reserve : Int32 = capacity[toIndex(station)] / 7;
        var target : Int32 = (stored - reserve) / 6 + station % 11 * 73;
        var release : Int32 = target;
        var ramp : Int32 = 230 + (station * 17 + basin * 7) % 200;
        if (release > previous_release[toIndex(station)] + ramp) {
          release := previous_release[toIndex(station)] + ramp;
        };
        if (release < previous_release[toIndex(station)] - ramp) {
          release := previous_release[toIndex(station)] - ramp;
        };
        if (release < 0) {
          release := 0;
        };
        if (release > stored) {
          release := stored;
        };
        if (release > 3460) {
          release := 3460;
        };
        var remaining : Int32 = stored - release;
        var spill : Int32 = 0;
        if (remaining > capacity[toIndex(station)]) {
          spill := remaining - capacity[toIndex(station)];
          remaining := capacity[toIndex(station)];
        };
        var supply : Int32 = release + spill;
        if (supply < demand) {
          irrigation_shortfall[toIndex(station)] := irrigation_shortfall[toIndex(station)] + demand - supply;
        };
        var allocation : Int32 = demand;
        if (allocation > supply / 3) {
          allocation := supply / 3;
        };
        upstream := supply - allocation;
        energy := energy + release * (12 + remaining / 1024);
        overflow := overflow + spill;
        pool[toIndex(station)] := remaining;
        previous_release[toIndex(station)] := release;
        station := station + 1;
      };
      digest := mix(digest, energy);
      digest := mix(digest, overflow);
      day := day + 1;
    };
    station := 0;
    while (station < 48) {
      digest := mix(digest, pool[toIndex(station)]);
      digest := mix(digest, irrigation_shortfall[toIndex(station)]);
      station := station + 1;
    };
    basin := basin + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
