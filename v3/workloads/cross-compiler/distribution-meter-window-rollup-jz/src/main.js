function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Reduces metered charging sessions into district tariff ledgers and reports interval deltas.
const district_energy = new Int32Array(new ArrayBuffer(4 * 72), 0, 72)
const district_revenue = new Int32Array(new ArrayBuffer(4 * 72), 0, 72)
const service_class = new Int32Array(new ArrayBuffer(4 * 72), 0, 72)

function __workloadChecksum() {
  let digest = 17
  let billing_day = 0
  while (billing_day < 24) {
    let district = 0
    while (district < 72) {
      district_energy[district] = 0
      district_revenue[district] = 0
      service_class[district] = 0
      district = district + 1
    }
    let session = 0
    while (session < 4096) {
      district = (session * 97 + quot(session, 19) * 43 + billing_day * 31) % 72
      let delivered = 40 + (session * 97 + quot(session, 7) * 137 + billing_day * 41) % 931
      let hour = (session * 19 + billing_day * 17) % 24
      let tariff = 17 + district % 9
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
    while (district < 72) {
      digest = mix(digest, district_energy[district] + 1000000)
      digest = mix(digest, district_revenue[district] + 3000000)
      digest = mix(digest, service_class[district])
      district = district + 1
    }
    billing_day = billing_day + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
