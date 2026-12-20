{.push checks: off.}

var district_energy: array[72, int32]
var district_revenue: array[72, int32]
var service_class: array[72, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Reduces metered charging sessions into district tariff ledgers and reports interval deltas.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var billing_day: int32 = 0
  while (billing_day < 24):
    zeroMem(addr district_energy[0], sizeof(district_energy))
    zeroMem(addr district_revenue[0], sizeof(district_revenue))
    zeroMem(addr service_class[0], sizeof(service_class))
    var district: int32 = 0
    var session: int32 = 0
    while (session < 4096):
      district = (session * 97 + (session div 19) * 43 + billing_day * 31) mod 72
      var delivered: int32 = 40 + (session * 97 + (session div 7) * 137 + billing_day * 41) mod 931
      var hour: int32 = (session * 19 + billing_day * 17) mod 24
      var tariff: int32 = 17 + district mod 9
      if (hour >= 16 and hour < 21):
        tariff = tariff + 11
      if ((session + billing_day * 7) mod 37 == 0):
        district_revenue[district] = district_revenue[district] - delivered * tariff
        district_energy[district] = district_energy[district] - delivered
      else:
        district_revenue[district] = district_revenue[district] + delivered * tariff
        district_energy[district] = district_energy[district] + delivered
        service_class[district] = service_class[district] + 1
      session = session + 1
    district = 0
    while (district < 72):
      digest = mix(digest, district_energy[district] + 1000000)
      digest = mix(digest, district_revenue[district] + 3000000)
      digest = mix(digest, service_class[district])
      district = district + 1
    billing_day = billing_day + 1
  return digest
