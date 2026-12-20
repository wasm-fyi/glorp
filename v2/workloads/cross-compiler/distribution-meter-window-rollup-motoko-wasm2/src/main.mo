import Prim "mo:⛔";

func toIndex(n : Int32) : Nat { assert n >= 0; Prim.abs(Prim.int32ToInt(n)) };

// Fold benchmark outputs in the same order as the independent model.
func mix(digest : Int32, value : Int32) : Int32 {
  return (digest * 31 + value) % 16777213;
};

// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
let district_energy = Prim.Array_init<Int32>(72, 0);
let district_revenue = Prim.Array_init<Int32>(72, 0);
let service_class = Prim.Array_init<Int32>(72, 0);
func benchmark() : Int {
  var digest : Int32 = 17;
  var billing_day : Int32 = 0;
  while (billing_day < 24) {
    var district : Int32 = 0;
    while (district < 72) {
      district_energy[toIndex(district)] := 0;
      district_revenue[toIndex(district)] := 0;
      service_class[toIndex(district)] := 0;
      district := district + 1;
    };
    var session : Int32 = 0;
    while (session < 4096) {
      district := (session * 97 + (session / 19) * 43 + billing_day * 31) % 72;
      var delivered : Int32 = 40 + (session * 97 + (session / 7) * 137 + billing_day * 41) % 931;
      var hour : Int32 = (session * 19 + billing_day * 17) % 24;
      var tariff : Int32 = 17 + district % 9;
      if (hour >= 16 and hour < 21) {
        tariff := tariff + 11;
      };
      if ((session + billing_day * 7) % 37 == 0) {
        district_revenue[toIndex(district)] := district_revenue[toIndex(district)] - delivered * tariff;
        district_energy[toIndex(district)] := district_energy[toIndex(district)] - delivered;
      } else {
        district_revenue[toIndex(district)] := district_revenue[toIndex(district)] + delivered * tariff;
        district_energy[toIndex(district)] := district_energy[toIndex(district)] + delivered;
        service_class[toIndex(district)] := service_class[toIndex(district)] + 1;
      };
      session := session + 1;
    };
    district := 0;
    while (district < 72) {
      digest := mix(digest, district_energy[toIndex(district)] + 1000000);
      digest := mix(digest, district_revenue[toIndex(district)] + 3000000);
      digest := mix(digest, service_class[toIndex(district)]);
      district := district + 1;
    };
    billing_day := billing_day + 1;
  };
  return Prim.int32ToInt(digest);
};
Prim.debugPrint(debug_show benchmark());
