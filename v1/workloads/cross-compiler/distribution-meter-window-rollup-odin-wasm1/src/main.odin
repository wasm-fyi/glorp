package main

district_energy: [72]i32
district_revenue: [72]i32
service_class: [72]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  billing_day: i32 = 0
  for (billing_day < 24) {
    district: i32 = 0
    for (district < 72) {
      district_energy[district] = 0
      district_revenue[district] = 0
      service_class[district] = 0
      district = district + 1
    }
    session: i32 = 0
    for (session < 4096) {
      district = (session * 97 + (session / 19) * 43 + billing_day * 31) % 72
      delivered: i32 = 40 + (session * 97 + (session / 7) * 137 + billing_day * 41) % 931
      hour: i32 = (session * 19 + billing_day * 17) % 24
      tariff: i32 = 17 + district % 9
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
