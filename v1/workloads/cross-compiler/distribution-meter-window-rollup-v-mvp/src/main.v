module main

__global (
    district_energy []int
    district_revenue []int
    service_class []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
@[export: 'benchmark']
fn benchmark() int {
    if district_energy.len == 0 {
        district_energy = []int{len: 72, init: 0}
    }
    if district_revenue.len == 0 {
        district_revenue = []int{len: 72, init: 0}
    }
    if service_class.len == 0 {
        service_class = []int{len: 72, init: 0}
    }
  mut digest := 17
  mut billing_day := 0
  for billing_day < 24 {
    mut district := 0
    for district < 72 {
      district_energy[district] = 0
      district_revenue[district] = 0
      service_class[district] = 0
      district = district + 1
    }
    mut session := 0
    for session < 4096 {
      district = (session * 97 + (session / 19) * 43 + billing_day * 31) % 72
      mut delivered := 40 + (session * 97 + (session / 7) * 137 + billing_day * 41) % 931
      mut hour := (session * 19 + billing_day * 17) % 24
      mut tariff := 17 + district % 9
      if hour >= 16 && hour < 21 {
        tariff = tariff + 11
      }
      if (session + billing_day * 7) % 37 == 0 {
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
    for district < 72 {
      digest = mix(digest, district_energy[district] + 1000000)
      digest = mix(digest, district_revenue[district] + 3000000)
      digest = mix(digest, service_class[district])
      district = district + 1
    }
    billing_day = billing_day + 1
  }
  return digest
}
