// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
const district_energy = new StaticArray<i32>(72);
const district_revenue = new StaticArray<i32>(72);
const service_class = new StaticArray<i32>(72);
export function benchmark(): i32 {
  let digest = 17;
  let billing_day = 0;
  while (billing_day < 24) {
    memory.fill(changetype<usize>(district_energy), 0, 72 * sizeof<i32>());
    memory.fill(changetype<usize>(district_revenue), 0, 72 * sizeof<i32>());
    memory.fill(changetype<usize>(service_class), 0, 72 * sizeof<i32>());
    let district = 0;
    let session = 0;
    while (session < 4096) {
      district = (session * 97 + (session / 19) * 43 + billing_day * 31) % 72;
      let delivered = 40 + (session * 97 + (session / 7) * 137 + billing_day * 41) % 931;
      let hour = (session * 19 + billing_day * 17) % 24;
      let tariff = 17 + district % 9;
      if (hour >= 16 && hour < 21) {
        tariff = tariff + 11;
      }
      if ((session + billing_day * 7) % 37 == 0) {
        district_revenue[district] = district_revenue[district] - delivered * tariff;
        district_energy[district] = district_energy[district] - delivered;
      } else {
        district_revenue[district] = district_revenue[district] + delivered * tariff;
        district_energy[district] = district_energy[district] + delivered;
        service_class[district] = service_class[district] + 1;
      }
      session = session + 1;
    }
    district = 0;
    while (district < 72) {
      digest = mix(digest, district_energy[district] + 1000000);
      digest = mix(digest, district_revenue[district] + 3000000);
      digest = mix(digest, service_class[district]);
      district = district + 1;
    }
    billing_day = billing_day + 1;
  }
  return digest;
}
