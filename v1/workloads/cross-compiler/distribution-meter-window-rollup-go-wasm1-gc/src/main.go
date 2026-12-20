package main

var district_energy [72]int32
var district_revenue [72]int32
var service_class [72]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var billing_day int32 = 0
  for (billing_day < 24) {
    var district int32 = 0
    for (district < 72) {
      district_energy[district] = 0
      district_revenue[district] = 0
      service_class[district] = 0
      district = district + 1
    }
    var session int32 = 0
    for (session < 4096) {
      district = (session * 97 + (session / 19) * 43 + billing_day * 31) % 72
      var delivered int32 = 40 + (session * 97 + (session / 7) * 137 + billing_day * 41) % 931
      var hour int32 = (session * 19 + billing_day * 17) % 24
      var tariff int32 = 17 + district % 9
      if (hour >= 16 && hour < 21) {
        tariff = tariff + 11
      }
      if ((session + billing_day * 7) % 37 == 0) {
        district_revenue[district] = district_revenue[district] - delivered * tariff
        district_energy[district] = district_energy[district] - delivered
      } else {
        district_revenue[district] = district_revenue[district] + delivered * tariff
        district_energy[district] = district_energy[district] + delivered
        service_class[district] = service_class[district] + 1
      }
      session = session + 1
    }
    district = 0
    for (district < 72) {
      digest = mix(digest, district_energy[district] + 1000000)
      digest = mix(digest, district_revenue[district] + 3000000)
      digest = mix(digest, service_class[district])
      district = district + 1
    }
    billing_day = billing_day + 1
  }
  return digest
}

func main() {}
